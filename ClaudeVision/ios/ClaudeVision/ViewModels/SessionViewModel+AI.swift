import Foundation
import UIKit
import UserNotifications

/// The paid model seen from the phone: free commands first, then the server's budget,
/// its settings, and Live Vision.
extension SessionViewModel {

    // MARK: - Answered on the phone

    func runOnPhone(_ intent: Intent) async {
        let french = Locale(identifier: "fr_FR")
        switch intent {
        case .time:
            say("Il est \(Date().formatted(.dateTime.hour().minute().locale(french))).")
        case .date:
            say("On est \(Date().formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(french))).")
        case .calculate(let result):
            say("Ça fait \(result.formatted(.number.precision(.fractionLength(0...4)).locale(french))).")
        case .battery:
            say(batterySentence())
        case .volume:
            say("iOS ne me laisse pas régler le volume. Glisse sur la branche des lunettes, ou utilise les boutons de l'iPhone.")
        case .readText:
            guard !config.cameraOff else { return say("La caméra est désactivée.") }
            guard let picture = await rayBanManager.captureFrame() else { return say("Je n'ai pas pu prendre d'image.") }
            let read = await OnDevice.readText(picture)
            say(read.map { String($0.prefix(900)) } ?? "Je ne vois aucun texte lisible.")
        case .open(let app):
            guard let address = Intent.apps[app], let url = URL(string: address) else { return say("Je ne sais pas ouvrir ça.") }
            guard UIApplication.shared.applicationState == .active else {
                return say("iOS ne me laisse pas ouvrir une app quand Argos est en arrière-plan.")
            }
            say(await UIApplication.shared.open(url) ? "J'ouvre." : "Je n'ai pas pu l'ouvrir : est-elle installée ?")
        case .profile(let name):
            await setProfile(name)
            say(["offline": "Mode hors ligne : plus rien ne part chez Claude.",
                 "economy": "Mode économie.", "balanced": "Mode équilibré.",
                 "performance": "Mode performance."][name] ?? "C'est fait.")
        case .paidOff:
            say(await updateAI(["paidDisabled": true])
                ? "Requêtes payantes coupées." : "Je n'ai pas pu joindre le serveur. Passe en mode hors ligne pour ne rien envoyer.")
        case .spending:
            await refreshUsage()
            guard let usage else { return say("Je n'ai pas les chiffres : le serveur ne répond pas.") }
            guard usage.configured else { return say("Aucune clé API sur le serveur : tu n'as rien dépensé par Argos.") }
            say("Tu as dépensé \(UsageReport.dollars(usage.stats.spentUSD)) sur \(UsageReport.dollars(usage.stats.budgetUSD)) ce mois-ci.")
        case .stop:
            stopEverything()
        default:
            break
        }
    }

    private func batterySentence() -> String {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel // -1 when unknown, as in the simulator
        var parts = [level >= 0 ? "iPhone à \(Int((level * 100).rounded())) pour cent" : "batterie de l'iPhone inconnue"]
        parts.append(glassesBattery.map { "lunettes à \($0) pour cent" } ?? "lunettes non connectées")
        return parts.joined(separator: ", ") + "."
    }

    /// "Stop": drop the request, be quiet, and end Live Vision.
    func stopEverything() {
        bridge.cancel()
        waitingQuestion = nil
        stopLiveVision()
        speechManager.stopSpeaking()
        isProcessing = false
        speechManager.playEarcon(up: false)
        if isLive { startListening() } else { state = .idle }
    }

    /// Asked for from the screen, with its price shown next to the button.
    func askPremium(_ text: String) async {
        await handleUserSpeech(text, premium: true)
    }

    // MARK: - Server settings and figures

    func refreshUsage() async {
        do {
            var report = try await server.usage()
            // The phone decides the profile: a change made while the server was away reaches it now.
            if report.settings.profile != config.aiProfile {
                report = try await server.updateAI(["profile": config.aiProfile])
            }
            usage = report
            usageError = nil
            await sendLocalCount()
        } catch ArgosServer.Failure.refused(404) {
            usageError = "Le serveur est plus ancien que l'app : relance l'installation dessus."
        } catch {
            usageError = "Serveur injoignable."
        }
    }

    /// False when the server could not be told.
    @discardableResult
    func updateAI(_ patch: [String: Any]) async -> Bool {
        do {
            usage = try await server.updateAI(patch)
            usageError = nil
            return true
        } catch {
            usageError = "Le serveur n'a pas pris le changement."
            return false
        }
    }

    func setProfile(_ name: String) async {
        config.aiProfile = name
        if name == "offline" { stopLiveVision() }
        await updateAI(["profile": name])
    }

    func saveAPIKey(_ key: String) async -> Bool {
        do {
            usage = try await server.setAPIKey(key)
            usageError = nil
            return true
        } catch {
            usageError = "La clé n'a pas été enregistrée."
            return false
        }
    }

    func countLocal() {
        UserDefaults.standard.set(UserDefaults.standard.integer(forKey: "localCount") + 1, forKey: "localCount")
        if isConnected { Task { await sendLocalCount() } }
    }

    private func sendLocalCount() async {
        let count = min(UserDefaults.standard.integer(forKey: "localCount"), 1000)
        guard count > 0, usage != nil else { return }
        UserDefaults.standard.set(0, forKey: "localCount")
        do { try await server.reportLocal(count) } catch {
            UserDefaults.standard.set(UserDefaults.standard.integer(forKey: "localCount") + count, forKey: "localCount")
        }
    }

    /// A threshold of the monthly budget: said by a notification, no paid account needed.
    func budgetPassed(_ level: Int) async {
        await refreshUsage()
        if level >= 100 { stopLiveVision() }
        let content = UNMutableNotificationContent()
        content.title = "Budget Argos : \(level) %"
        content.body = level >= 100 ? "Les requêtes payantes sont bloquées jusqu'au mois prochain."
            : level >= 90 ? "Mode économie activé." : "Regarde le détail dans Intelligence."
        content.sound = .default
        let center = UNUserNotificationCenter.current()
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        try? await center.add(UNNotificationRequest(identifier: "budget-\(level)", content: content, trigger: nil))
    }

    // MARK: - Live Vision

    /// Looks every few seconds, and asks only when the scene changed. The glasses' capture
    /// light stays on for as long as it runs. Stops by itself after five minutes, and the
    /// server stops it at the frame or spending limit.
    func startLiveVision() {
        guard !liveVision, isConnected, !config.cameraOff, config.aiProfile != "offline", usage?.usesAPI == true else { return }
        liveVision = true
        liveCaption = nil
        rayBanManager.keepCameraOn = true
        Task { await rayBanManager.startCamera() }
        liveTask = Task { [weak self] in
            var seen: UInt64?
            let end = Date().addingTimeInterval(5 * 60)
            while !Task.isCancelled, Date() < end {
                try? await Task.sleep(for: .seconds(max(self?.config.liveInterval ?? 5, 3)))
                guard let self, !Task.isCancelled else { return }
                guard !self.isProcessing, !self.speechManager.isSpeaking,
                      let frame = self.rayBanManager.latestImage?.jpegData(compressionQuality: 0.7),
                      let look = VisionPrep.fingerprint(frame) else { continue }
                if let seen, !VisionPrep.differs(seen, look) { continue }
                seen = look
                self.bridge.sendMessage(text: "Décris en une courte phrase ce que tu vois maintenant.",
                                        image: VisionPrep.downscaled(frame, maxSide: 768, quality: 0.7),
                                        source: "rayban", live: true)
            }
            if !Task.isCancelled { self?.stopLiveVision() }
        }
    }

    func stopLiveVision() {
        guard liveVision else { return }
        liveVision = false
        liveTask?.cancel()
        liveTask = nil
        liveCaption = nil
        rayBanManager.keepCameraOn = config.cameraAlways
    }

    func liveReply(_ reply: ServerReply) {
        guard liveVision else { return }
        if let reason = reply.blocked {
            if reason == "rate" { return }
            stopLiveVision()
            return say(reply.text)
        }
        liveCaption = reply.text
        // Never over the user's own words or another answer.
        guard isLive, !isProcessing, !speechManager.isSpeaking,
              currentTranscription.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        state = .speaking
        speechManager.speak(reply.text)
        observeSpeechCompletion()
    }
}
