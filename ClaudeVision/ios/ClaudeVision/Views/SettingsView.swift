import AppIntents
import SwiftUI

struct SettingsView: View {
    @Binding var config: ClaudeConfig
    let isConnected: Bool
    let frameSourceStatus: FrameSourceStatus
    @ObservedObject var rayBanManager: RayBanManager
    let onConnect: () -> Void
    let onConnectGlasses: () -> Void
    var onPreviewVoice: (() -> Void)? = nil

    private enum Check: Equatable {
        case running
        case passed(String)
        case failed(String)
    }

    @State private var serverCheck: Check?
    @State private var homeCheck: Check?
    @State private var showInstructions = false
    @State private var showHomeAssistant = false
    @State private var confirmingErase = false
    @State private var haToken: String = HomeAssistantToken.load()
    @State private var haVoices: [(id: String, name: String)] = []
    @AppStorage("logSpeech") private var logSpeech = false

    var body: some View {
        Screen(title: "Réglages") {
            serverCard
            glassesCard
            voiceCard
            siriCard
            homeAssistantCard
            privacyCard
            Text(version)
                .font(.caption)
                .foregroundStyle(Theme.soft)
                .frame(maxWidth: .infinity)
                .padding(.top, 10)
        }
        .sheet(isPresented: $showInstructions) { RayBanInstructionsView() }
    }

    // MARK: - Server

    private var serverCard: some View {
        group("Serveur", status: isConnected ? "En ligne" : "Injoignable", ready: isConnected) {
            field("Adresse", "serveur.tailnet.ts.net", text: $config.gatewayHost)
            Divider()
            field("Autre adresse", "Facultative", text: $config.awayHost)
            Divider()
            LabeledContent("Port") {
                TextField("18790", value: $config.gatewayPort, format: .number.grouping(.never))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
            }
            Divider()
            LabeledContent("Jeton") {
                SecureField("À coller", text: $config.channelToken)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.trailing)
            }
            HStack(spacing: 10) {
                action("Tester") { testServer() }
                    .disabled(serverCheck == .running)
                action("Se connecter", prominent: true, perform: onConnect)
            }
            result(serverCheck)
        } footer: {
            "Le plus simple : scanne avec l'appareil photo le QR affiché par le serveur."
        }
    }

    // MARK: - Glasses

    private var glassesCard: some View {
        group("Lunettes", status: rayBanManager.isRegistered ? "Autorisées" : "À autoriser",
              ready: rayBanManager.isRegistered) {
            LabeledContent(rayBanManager.hasActiveDevice ? rayBanManager.glassesName : "Aucune paire connectée") {
                Text(frameSourceStatus.label)
                    .foregroundStyle(frameSourceStatus.isConnected ? Theme.blue : Theme.soft)
            }
            if !rayBanManager.isRegistered {
                action("Autoriser dans Meta AI", prominent: true, perform: onConnectGlasses)
            }
            Divider()
            choice("Caméra", selection: $config.cameraMode,
                   options: [("auto", "Auto"), ("always", "Toujours"), ("off", "Jamais")])
            hint(cameraDetail)
            Divider()
            Toggle("Photos en haute qualité", isOn: $config.highQualityPhotos)
            hint("Une vraie photo des lunettes, plus nette, un peu plus lente.")
            Divider()
            Button("Guide d'installation") { showInstructions = true }
        }
    }

    private var cameraDetail: String {
        switch config.cameraMode {
        case "always": return "Chaque question part avec une photo. Plus rapide, consomme plus de batterie, et le voyant des lunettes reste allumé."
        case "off": return "Aucune photo, même avec un double appui."
        default: return "Regarde quand tu le demandes (« c'est quoi ça ? », « regarde ») ou au double appui, puis s'éteint."
        }
    }

    // MARK: - Voice

    private var voiceCard: some View {
        group("Voix") {
            LabeledContent("Langue parlée") {
                Picker("Langue parlée", selection: $config.language) {
                    ForEach(ClaudeConfig.supportedLanguages, id: \.id) { Text($0.name).tag($0.id) }
                }
                .labelsHidden()
            }
            Divider()
            choice("Écoute", selection: $config.listenMode,
                   options: [("wake", "Mot clé"), ("always", "Toujours"), ("manual", "Bouton")])
            if config.listenMode == "wake" {
                field("Mot clé", "Argos", text: $config.wakeWord)
            } else if config.listenMode == "always" {
                hint("Toutes les phrases partent, y compris celles des personnes autour de toi et de la télé.")
            }
            Divider()
            LabeledContent("Silence avant envoi") {
                Text("\(config.speechPauseThreshold.formatted(.number.precision(.fractionLength(1)))) s").monospacedDigit()
            }
            Slider(value: $config.speechPauseThreshold, in: 0.5...3.0, step: 0.5) { Text("Silence avant envoi") }
            LabeledContent("Vitesse de la voix") {
                Text(abs(config.speechRate - 1) < 0.05
                     ? "Normale" : "\(config.speechRate.formatted(.number.precision(.fractionLength(1))))×")
                    .monospacedDigit()
            }
            Slider(value: $config.speechRate, in: 0.7...1.5, step: 0.1) {
                Text("Vitesse de la voix")
            } onEditingChanged: { editing in
                // Let go of the slider to hear the new speed.
                if !editing { onPreviewVoice?() }
            }
            Divider()
            Toggle("Son pendant la réflexion", isOn: $config.thinkingSound)
            hint("Une pulsation douce dans les lunettes jusqu'à la réponse.")
        } footer: {
            "Pour une voix plus naturelle, télécharge une voix améliorée : Réglages de l'iPhone, Accessibilité, Contenu énoncé, Voix."
        }
    }

    // MARK: - Siri

    private var siriCard: some View {
        group("Siri et Raccourcis") {
            hint("Dis à Siri « Demander à Argos », « Noter avec Argos » ou « Prochain train avec Argos ». Noter et les trains marchent sans ouvrir l'app.")
            ShortcutsLink()
        }
    }

    // MARK: - Home Assistant

    private var homeAssistantCard: some View {
        group("Maison connectée", status: config.homeAssistantBaseURL == nil ? "Facultatif" : "Home Assistant",
              ready: config.homeAssistantBaseURL != nil) {
            DisclosureGroup("Réglages de Home Assistant", isExpanded: $showHomeAssistant) {
                VStack(alignment: .leading, spacing: 12) {
                    field("Adresse", "serveur.tailnet.ts.net:8123", text: $config.homeAssistantURL)
                    LabeledContent("Jeton") {
                        SecureField("Longue durée", text: $haToken)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .multilineTextAlignment(.trailing)
                            .onChange(of: haToken) { _, new in HomeAssistantToken.save(new) }
                    }
                    LabeledContent("Voix des réponses") {
                        Picker("Voix des réponses", selection: $config.homeAssistantVoice) {
                            Text("Celle de l'iPhone").tag("")
                            ForEach(haVoices, id: \.id) { Text($0.name).tag($0.id) }
                            if !config.homeAssistantVoice.isEmpty && !haVoices.contains(where: { $0.id == config.homeAssistantVoice }) {
                                Text(config.homeAssistantVoice).tag(config.homeAssistantVoice)
                            }
                        }
                        .labelsHidden()
                    }
                    Toggle("Essayer Home Assistant d'abord", isOn: $config.homeAssistantFirst)
                    action("Tester") { testHomeAssistant() }
                        .disabled(homeCheck == .running)
                    result(homeCheck)
                }
                .padding(.top, 12)
            }
        }
        .task(id: config.homeAssistantURL + haToken) { await loadHAVoices() }
    }

    // MARK: - Privacy

    private var privacyCard: some View {
        group("Confidentialité") {
            Toggle("Consigner ce qui est dit", isOn: $logSpeech)
            hint("Pour le dépannage seulement. Sinon le journal note la longueur des phrases, jamais leur texte.")
            Divider()
            ShareLink("Partager le journal", item: FileLog.url)
            Divider()
            Button("Effacer le journal", role: .destructive) { confirmingErase = true }
                .foregroundStyle(Theme.warn)
                .confirmationDialog("Effacer le journal ?", isPresented: $confirmingErase, titleVisibility: .visible) {
                    Button("Effacer", role: .destructive) { FileLog.erase() }
                }
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "Argos \(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }

    // MARK: - Building blocks

    /// A serif title, a glass card of rows and, if useful, a line under it.
    private func group<Rows: View>(_ title: String, status: String? = nil, ready: Bool = false,
                                   @ViewBuilder rows: () -> Rows, footer: () -> String = { "" }) -> some View {
        let content = rows()
        let note = footer()
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.serif(.title2)).accessibilityAddTraits(.isHeader)
                Spacer()
                if let status {
                    Text(status).font(.footnote.weight(.semibold)).foregroundStyle(ready ? Theme.blue : Theme.soft)
                }
            }
            VStack(alignment: .leading, spacing: 12) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .card()
            if !note.isEmpty { hint(note).padding(.horizontal, 4) }
        }
        .padding(.top, 10)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
    }

    private func field(_ label: String, _ placeholder: String, text: Binding<String>) -> some View {
        LabeledContent(label) {
            TextField(placeholder, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .multilineTextAlignment(.trailing)
        }
    }

    private func choice(_ label: String, selection: Binding<String>, options: [(value: String, name: String)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
            Picker(label, selection: selection) {
                ForEach(options, id: \.value) { Text($0.name).tag($0.value) }
            }
            .pickerStyle(.segmented)
        }
    }

    @ViewBuilder
    private func action(_ title: String, prominent: Bool = false, perform: @escaping () -> Void) -> some View {
        let button = Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            perform()
        } label: {
            Text(title).frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        if prominent {
            button.buttonStyle(.glassProminent).foregroundStyle(Theme.onBlue)
        } else {
            button.buttonStyle(.glass)
        }
    }

    @ViewBuilder
    private func result(_ check: Check?) -> some View {
        switch check {
        case .running: ProgressView().frame(maxWidth: .infinity)
        case .passed(let text): Label(text, systemImage: "checkmark.circle.fill").font(.footnote).foregroundStyle(Theme.blue)
        case .failed(let text): Label(text, systemImage: "xmark.circle.fill").font(.footnote).foregroundStyle(Theme.warn)
        case nil: EmptyView()
        }
    }

    // MARK: - Checks

    private func testServer() {
        serverCheck = .running
        Task {
            do {
                let bridge = ClaudeBridge(config: config)
                _ = try await bridge.checkHealth()
                serverCheck = .passed(bridge.activeRoute == "away"
                                      ? "Le serveur répond, par l'autre adresse." : "Le serveur répond.")
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch {
                serverCheck = .failed("Pas de réponse. Vérifie l'adresse et que Tailscale est activé.")
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    private func homeRequest(_ path: String, base: URL) -> URLRequest {
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.timeoutInterval = 5
        request.setValue("Bearer \(haToken.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        return request
    }

    /// Lists Home Assistant's speech engines (tts.* entities) for the voice picker.
    private func loadHAVoices() async {
        guard let base = config.homeAssistantBaseURL, !haToken.isEmpty else { haVoices = []; return }
        guard let (data, response) = try? await URLSession.shared.data(for: homeRequest("api/states", base: base)),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let states = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        haVoices = states.compactMap { state in
            guard let id = state["entity_id"] as? String, id.hasPrefix("tts.") else { return nil }
            let name = (state["attributes"] as? [String: Any])?["friendly_name"] as? String ?? id
            return (id, name)
        }.sorted { $0.name < $1.name }
    }

    private func testHomeAssistant() {
        guard let base = config.homeAssistantBaseURL, !haToken.isEmpty else {
            homeCheck = .failed("Il manque l'adresse ou le jeton.")
            return
        }
        homeCheck = .running
        Task {
            do {
                let (_, response) = try await URLSession.shared.data(for: homeRequest("api/", base: base))
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                homeCheck = code == 200 ? .passed("Home Assistant répond.")
                    : .failed(code == 401 ? "Jeton refusé." : "Réponse inattendue (HTTP \(code)).")
            } catch {
                homeCheck = .failed("Injoignable.")
            }
        }
    }
}

// MARK: - Ray-Ban Setup Instructions Sheet

struct RayBanInstructionsView: View {
    @Environment(\.dismiss) private var dismiss
    private let accentColor = Theme.blue

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Header
                    HStack(spacing: 16) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(accentColor.opacity(0.15))
                                .frame(width: 56, height: 56)
                            Image(systemName: "eyeglasses")
                                .font(.system(size: 28))
                                .foregroundStyle(accentColor)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Meta Ray-Ban Setup")
                                .font(.serif(.title2))
                            Text("Developer Mode Configuration")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.bottom, 4)

                    Divider()

                    // Prerequisites
                    sectionHeader("Prerequisites", icon: "checkmark.circle")
                    bulletPoint("Meta Ray-Ban Smart Glasses or Ray-Ban Display glasses")
                    bulletPoint("Meta AI app installed on this iPhone")
                    bulletPoint("Glasses paired and connected via Meta AI app")
                    linkButton("Download Meta AI App", url: "https://apps.apple.com/app/meta-ai/id1662457680")

                    Divider()

                    // Step-by-step
                    sectionHeader("Step 1: Pair Your Glasses", icon: "wave.3.right")
                    stepView(1, "Open the Meta AI app on your iPhone")
                    stepView(2, "Sign in with your Meta account")
                    stepView(3, "Follow the in-app pairing flow to connect your glasses via Bluetooth")
                    stepView(4, "Make sure glasses are fully updated (Meta AI app will prompt if needed)")

                    Divider()

                    sectionHeader("Step 2: Enable Developer Mode", icon: "wrench.and.screwdriver")
                    stepView(5, "In the Meta AI app, go to:\nSettings → App Info, then tap the app version number 5 times")
                    stepView(6, "Turn Developer Mode ON for your glasses (it can switch off after Meta AI or firmware updates)")
                    stepView(7, "Restart your glasses with the power switch: off, wait 5 seconds, on")

                    Divider()

                    sectionHeader("Step 3: Connect in Argos", icon: "eyeglasses")
                    stepView(8, "Return to Argos")
                    stepView(9, "Tap \"Connect Glasses via Meta AI\" and approve Argos in the Meta AI app")
                    stepView(10, "The first time, Meta AI asks for camera permission — tap Allow. Wear the glasses with the arms unfolded")
                    stepView(11, "Once connected, the camera feed from your glasses will appear in Argos")

                    Divider()

                    sectionHeader("Troubleshooting", icon: "questionmark.circle")
                    bulletPoint("\"Device unavailable\" or \"session keeps stopping\": turn the glasses off and on with the power switch, then reselect Meta Ray-Ban")
                    bulletPoint("Registration fails: check Developer Mode is still ON in Meta AI (updates can turn it off). Meta AI keeps one Developer Mode app at a time")
                    bulletPoint("No device found: glasses powered on, arms unfolded, connected to this iPhone in Meta AI")
                    bulletPoint("Glasses need update: open Meta AI and install the firmware update (Meta's SDK needs glasses firmware V130+)")
                    bulletPoint("App won't open after a week: a free Apple ID signature lasts 7 days — refresh Argos in AltStore")
                    linkButton("DAT Developer Docs", url: "https://wearables.developer.meta.com/docs/develop/")
                    linkButton("Meta SDK on GitHub", url: "https://github.com/meta/meta-wearables-dat-ios")

                    Spacer(minLength: 40)
                }
                .padding(20)
            }
            .background(PaperBackground())
            .foregroundStyle(Theme.ink)
            .navigationTitle("Ray-Ban Setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private func sectionHeader(_ title: LocalizedStringKey, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.headline)
            .foregroundStyle(accentColor)
    }

    private func bulletPoint(_ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "circle.fill")
                .font(.system(size: 5))
                .foregroundStyle(accentColor)
                .padding(.top, 7)
            Text(text)
                .font(.body)
        }
        .padding(.leading, 4)
    }

    private func stepView(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle()
                    .fill(accentColor)
                    .frame(width: 28, height: 28)
                Text(verbatim: "\(number)")
                    .font(.caption.bold())
                    .foregroundStyle(Theme.onBlue)
            }
            Text(text)
                .font(.body)
        }
        .padding(.leading, 4)
    }

    private func linkButton(_ title: LocalizedStringKey, url: String) -> some View {
        Link(destination: URL(string: url)!) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.right.square")
                Text(title)
            }
            .font(.subheadline)
            .foregroundStyle(accentColor)
        }
        .padding(.leading, 18)
    }
}
