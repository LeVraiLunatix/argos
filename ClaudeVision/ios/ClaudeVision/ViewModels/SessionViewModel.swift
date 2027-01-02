import Foundation
import Combine
import AVFoundation
import UIKit

enum SessionState: String {
    case disconnected = "Disconnected"
    case idle = "Ready"
    case standby = "Waiting for wake word"
    case listening = "Listening"
    case thinking = "Thinking"
    case speaking = "Speaking"
    /// "Button only" listening, waiting for the mic or glasses button.
    case paused = "Press to talk"

    /// Shown in the state pill, in the iPhone's language.
    var label: String {
        switch self {
        case .disconnected: return String(localized: "Disconnected")
        case .idle: return String(localized: "Ready")
        case .standby: return String(localized: "Waiting for wake word")
        case .listening: return String(localized: "Listening")
        case .thinking: return String(localized: "Thinking")
        case .speaking: return String(localized: "Speaking")
        case .paused: return String(localized: "Press to talk")
        }
    }
}

@MainActor
class SessionViewModel: ObservableObject {
    @Published var state: SessionState = .disconnected
    @Published var transcript: [TranscriptMessage] = []
    @Published var currentTranscription: String = ""
    @Published var isConnected: Bool = false
    @Published var errorMessage: String?
    @Published var isProcessing: Bool = false
    @Published var connectionMode: ClaudeBridge.ConnectionMode = .channel

    @Published var config: ClaudeConfig {
        didSet {
            bridge.updateConfig(config)
            speechManager.configureElevenLabs(
                apiKey: config.elevenLabsAPIKey,
                voiceId: config.elevenLabsVoiceId
            )
            speechManager.setVoice(config.elevenLabsVoiceId)
            speechManager.setRate(config.speechRate)
            speechManager.configureHomeAssistantVoice(baseURL: config.homeAssistantBaseURL, engineId: config.homeAssistantVoice)
            if speechManager.language != config.language {
                speechManager.setLanguage(config.language)
                // Restart recognition so the new language applies right away.
                if speechManager.isListening { startListening() }
            }
            if oldValue.listenMode != config.listenMode { listenModeChanged() }
            if oldValue.cameraMode != config.cameraMode { cameraModeChanged() }
            applyCameraSettings()
            config.save()
        }
    }

    // Frame sources
    // Remembered between launches so you don't have to reselect Meta Ray-Ban.
    // Glasses only: the iPhone-camera source was removed from the UI.
    @Published var activeFrameSource: FrameSourceType = .rayBan {
        didSet {
            UserDefaults.standard.set(activeFrameSource.rawValue, forKey: "activeFrameSource")
            switchFrameSource()
        }
    }
    @Published var frameSourceStatus: FrameSourceStatus = .disconnected
    @Published var glassesCameraOn = false
    /// The next request was started with a double press, so it should include what the glasses see.
    private var lookRequested = false
    /// The picture just sent to Claude, shown over the live preview for a moment.
    @Published var photoFlash: UIImage?
    /// When a request last included a picture. A follow-up shortly after, with the
    /// camera still on ("there, now you can see it"), gets a picture too.
    private var lastLookAt: Date?
    private static let lookFollowUpWindow: TimeInterval = 30
    @Published var rayBanFrame: UIImage?
    @Published var glassesBattery: Int?
    @Published var glassesCharging = false

    // Mode system
    @Published var modeManager = ModeManager()

    // QR/Barcode toast
    @Published var codeToastMessage: String?
    @Published var codeToastDetectedCode: DetectedCode?

    let bridge: ClaudeBridge
    let speechManager = SpeechManager()
    let cameraManager = CameraManager()
    let rayBanManager = RayBanManager()
    private var cancellables = Set<AnyCancellable>()

    // Modules. The capture, music and train ones keep working when the server is away.
    let captures = CaptureStore()
    let sona = SonaClient()
    let trains = TrainClient()
    @Published private(set) var tasks: [LaunchedTask] = LaunchedTask.load()
    /// Whether the server has a routine to fire; nil until it has said so.
    @Published private(set) var tasksReady: Bool?
    /// Changes when the glasses' 3D model has been downloaded.
    @Published private(set) var modelStamp = 0
    /// Argos is on: it listens, whether or not the server answers.
    @Published private(set) var isLive = false
    /// "Qu'est-ce que je note ?" was asked: the next sentence is the answer, for a short while.
    private var pending: (kind: PendingKind, asked: Date)?
    private enum PendingKind { case capture(Capture.Kind), task }
    private var server: ArgosServer { ArgosServer(config: bridge.config) }

    init(config: ClaudeConfig = ClaudeConfig.load()) {
        self.config = config
        self.bridge = ClaudeBridge(config: config)
        setupBindings()
        setupBridgeCallbacks()
        setupCodeDetection()
        rayBanManager.startMonitoringRegistration()
        speechManager.configureElevenLabs(
            apiKey: config.elevenLabsAPIKey,
            voiceId: config.elevenLabsVoiceId
        )
        speechManager.configureHomeAssistantVoice(baseURL: config.homeAssistantBaseURL, engineId: config.homeAssistantVoice)
        speechManager.setLanguage(config.language)
        speechManager.setRate(config.speechRate)

        // Forward Ray-Ban frames for SwiftUI reactivity
        rayBanManager.$latestImage
            .receive(on: RunLoop.main)
            .assign(to: &$rayBanFrame)

        rayBanManager.$batteryLevel.receive(on: RunLoop.main).assign(to: &$glassesBattery)
        rayBanManager.$isCharging.receive(on: RunLoop.main).assign(to: &$glassesCharging)
        rayBanManager.$cameraOn.receive(on: RunLoop.main).assign(to: &$glassesCameraOn)

        // Forward Ray-Ban connection status
        rayBanManager.$connectionStatus
            .receive(on: RunLoop.main)
            .sink { [weak self] status in
                guard let self, self.activeFrameSource == .rayBan else { return }
                self.frameSourceStatus = status
                if status.isConnected { self.autoStartListening() }
            }
            .store(in: &cancellables)

        // Forward bridge connection state
        bridge.$isConnected
            .receive(on: RunLoop.main)
            .assign(to: &$isConnected)

        bridge.$mode
            .receive(on: RunLoop.main)
            .assign(to: &$connectionMode)

        // Thinking sound: starts just after the "sent" taps, stops when the answer
        // arrives (or the request is dropped).
        $isProcessing
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] processing in
                guard let self else { return }
                if !processing { self.speechManager.stopThinkingSound(); return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                    guard let self, self.isProcessing, self.config.thinkingSound,
                          !self.speechManager.isSpeaking else { return }
                    self.speechManager.startThinkingSound()
                }
            }
            .store(in: &cancellables)

        // Set up from the dashboard's QR (claudevision://setup?host=…&port=…&token=…).
        NotificationCenter.default.publisher(for: .visionClaudeSetupLink)
            .compactMap { $0.object as? SetupLink }
            .receive(on: RunLoop.main)
            .sink { [weak self] link in
                // Any web page or message can open this link, so ask before switching servers.
                print("[Session] Setup link received: host \(link.host), port \(link.port); asking to confirm")
                self?.pendingSetup = link
            }
            .store(in: &cancellables)
    }

    /// A setup QR/link waiting for the user to confirm it on screen.
    @Published var pendingSetup: SetupLink?

    /// Says a short sample with the current voice and speed (from Settings).
    func previewVoice() {
        speechManager.stopSpeaking()
        speechManager.speak(config.isSpanish
            ? "Así sueno cuando te contesto."
            : config.languageCode == "fr" ? "Voilà ma voix quand je te réponds."
            : "This is how I sound when I answer.")
    }

    func applyPendingSetup() {
        guard let link = pendingSetup else { return }
        pendingSetup = nil
        print("[Session] Setup link applied: host \(link.host), port \(link.port)")
        config.gatewayHost = link.host
        config.gatewayPort = link.port
        config.channelToken = link.token
        disconnect()
        Task { await connect() }
    }

    // MARK: - Bridge Callbacks

    private func setupBridgeCallbacks() {
        // When Claude replies via the channel
        bridge.onReply = { [weak self] text, audioUrl in
            Task { @MainActor [weak self] in
                guard let self else { return }

                self.transcript.append(TranscriptMessage(role: .assistant, text: text))
                self.lastReplyAsked = text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?")
                self.isProcessing = false

                if let audioUrl, let url = URL(string: audioUrl) {
                    // Play TTS audio from channel server
                    self.state = .speaking
                    self.speechManager.playRemoteAudio(url: url) { [weak self] in
                        Task { @MainActor in
                            guard let self, self.isLive, self.state == .speaking else { return }
                            self.startListening(followUp: true)
                        }
                    }
                } else {
                    // Fallback to local TTS
                    self.state = .speaking
                    self.speechManager.speak(text)
                    self.observeSpeechCompletion()
                }
            }
        }

        bridge.onStatus = { [weak self] status in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if status == "connected" {
                    self.state = .idle
                    self.errorMessage = nil
                    try? AudioSessionManager.shared.configureForVoiceChat()
                    self.startActiveFrameSource()
                    self.autoStartListening()
                    Task { await self.refreshFromServer() }
                }
            }
        }

        bridge.onDisconnect = { [weak self] in
            Task { @MainActor in
                self?.state = .disconnected
            }
        }
    }

    // MARK: - QR/Barcode Detection

    private func setupCodeDetection() {
        cameraManager.$lastDetectedCode
            .compactMap { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] code in
                guard let self else { return }
                self.handleDetectedCode(code)
            }
            .store(in: &cancellables)
    }

    private func handleDetectedCode(_ code: DetectedCode) {
        if modeManager.activeMode.id == "qr_scanner" {
            // In QR Scanner mode: automatically send to Claude
            let message = scannedMessage(code)
            Task { await self.sendText(message) }
        } else {
            // In other modes: show a toast notification
            codeToastDetectedCode = code
            codeToastMessage = "\(code.type): \(code.value)"
            // Auto-dismiss toast after 5 seconds
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
                if self?.codeToastDetectedCode?.timestamp == code.timestamp {
                    self?.codeToastMessage = nil
                    self?.codeToastDetectedCode = nil
                }
            }
        }
    }

    func sendCodeToChat(_ code: DetectedCode) {
        codeToastMessage = nil
        codeToastDetectedCode = nil
        let message = scannedMessage(code)
        Task { await self.sendText(message) }
    }

    private func scannedMessage(_ code: DetectedCode) -> String {
        config.isSpanish
            ? "Escaneé un código \(code.type): \(code.value). ¿Qué es?"
            : "I scanned a \(code.type) code: \(code.value). What is this?"
    }

    func copyCodeToClipboard(_ code: DetectedCode) {
        UIPasteboard.general.string = code.value
        codeToastMessage = String(localized: "Copied!")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.codeToastMessage = nil
            self?.codeToastDetectedCode = nil
        }
    }

    // MARK: - Connection

    func connect() async {
        errorMessage = nil
        isLive = true
        try? AudioSessionManager.shared.configureForVoiceChat()
        startActiveFrameSource()
        autoStartListening()
        guard config.anyHostIsUsable else {
            errorMessage = config.hostProblem
            return
        }

        // Try channel mode first (WebSocket -> Claude Code session)
        bridge.mode = .channel
        bridge.connectWebSocket()

        // Also check health endpoint for status
        do {
            let health = try await bridge.checkHealth()
            if health.status == "ok" {
                print("[Session] Channel server health OK")
            }
        } catch {
            print("[Session] Health check failed (channel may still connect via WS): \(error.localizedDescription)")
        }
    }

    func disconnect() {
        isLive = false
        speechManager.shutdownMic()
        speechManager.stopSpeaking()
        cameraManager.stop()
        rayBanManager.stop()
        bridge.disconnect()
        frameSourceStatus = .disconnected
        state = .disconnected
    }

    /// Back in front: the server may have been away long enough for the retries to stop.
    func resume() {
        guard isLive else { return }
        if isConnected {
            Task { await refreshFromServer() }
        } else if config.anyHostIsUsable {
            bridge.connectWebSocket()
        }
    }

    func connectGlasses() async {
        await rayBanManager.register()
    }

    // MARK: - Frame Source

    private func switchFrameSource() {
        cameraManager.stop()
        rayBanManager.stop()

        if activeFrameSource == .rayBan {
            // Reconfigure audio session for Bluetooth, then route mic
            try? AudioSessionManager.shared.configureForVoiceChat()
            // Retry mic routing after DAT SDK has had time to set up streaming
            // The SDK may reset the audio route when it starts
            // No timed re-routing here: changing the audio route while the DAT session starts makes the glasses report "Device unavailable".
            if isLive && !speechManager.isListening {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                    self?.startListening()
                }
            }
        }
        startActiveFrameSource()
    }

    private func startActiveFrameSource() {
        do {
            switch activeFrameSource {
            case .iPhone:
                cameraManager.configure(frameInterval: config.videoFrameInterval, jpegQuality: config.videoJPEGQuality)
                try cameraManager.start()
                frameSourceStatus = .connected
            case .rayBan:
                rayBanManager.configure(frameInterval: config.videoFrameInterval, jpegQuality: config.videoJPEGQuality)
                try rayBanManager.start()
            }
            errorMessage = nil
        } catch {
            frameSourceStatus = .error(error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Interrupt

    func interruptSpeaking() {
        speechManager.stopSpeaking()
        print("[Session] Speaking interrupted by user — resuming listening")
        // Brief delay for audio session to settle after stopping playback
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.startListening()
        }
    }

    // MARK: - Voice

    func toggleListening() {
        if state == .standby {
            talkPressed("screen")
            return
        }
        if speechManager.isListening {
            speechManager.stopListening()
            state = .idle
        } else {
            startListening()
        }
    }

    /// Wake-word mode: true while what's said next will be sent without the wake word
    /// (after the wake word alone, a glasses button press, or a reply that asked a question).
    private var armed = false
    private var micRetryPending = false
    private var micFailures = 0
    private var currentRequestId: UUID?
    private var armTimer: Timer?
    /// The last reply ended with a question, so a follow-up is expected.
    private var lastReplyAsked = false
    private static let followUpWindow: TimeInterval = 8
    private static let buttonWindow: TimeInterval = 10

    private var wakeMode: Bool { config.listenMode == "wake" }
    /// "Button only": nothing is recognized until the mic or glasses button is pressed.
    var manualMode: Bool { config.listenMode == "manual" }
    private var buttonOnly: Bool { manualMode }

    /// Main-screen mic button. It means "talk" in every listening mode:
    /// tap, talk, tap again to send now (or it sends after a pause). With nothing said yet,
    /// the second tap cancels. While Claude speaks, the screen interrupts instead.
    func micButtonTapped() {
        guard isLive else { return }
        let hearingRequest = speechManager.isListening && (armed || config.listenMode == "always")
        if hearingRequest {
            if speechManager.finishNow() { return }
            if armed { disarm(tone: true); return }
        }
        talkPressed("screen")
    }

    private func listenModeChanged() {
        armTimer?.invalidate()
        armed = false
        guard isLive else { return }
        if manualMode {
            speechManager.stopListening()
            speechManager.ensureMicRunning()
            state = .paused
        } else {
            startListening()
        }
    }

    /// Start the mic by itself once both Claude and the glasses video are up,
    /// so the wake word works without pressing anything first. Waits a moment so
    /// the glasses' audio route isn't changed while their session is starting.
    func autoStartListening() {
        guard isLive, frameSourceStatus.isConnected else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.isLive, !self.speechManager.isListening,
                  !self.speechManager.isSpeaking, !self.isProcessing else { return }
            print("[Session] Auto-starting listening")
            self.startListening()
        }
    }

    func startListening(followUp: Bool) {
        if followUp && (wakeMode || buttonOnly) && lastReplyAsked { arm(for: Self.followUpWindow) }
        startListening()
    }

    private func arm(for seconds: TimeInterval) {
        armed = true
        if state == .standby || state == .paused { state = .listening }
        scheduleDisarm(after: seconds)
    }

    private func scheduleDisarm(after seconds: TimeInterval) {
        armTimer?.invalidate()
        armTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.armed else { return }
                // Still talking: wait for the pause instead of cutting off mid-sentence.
                if !self.speechManager.transcribedText.trimmingCharacters(in: .whitespaces).isEmpty {
                    self.scheduleDisarm(after: 1.5)
                    return
                }
                self.disarm(tone: true)
            }
        }
    }

    private func disarm(tone: Bool) {
        armTimer?.invalidate()
        armTimer = nil
        guard armed else { return }
        armed = false
        if buttonOnly && (state == .listening || state == .standby) {
            // Voice note / paused mic: stop hearing until the next press.
            speechManager.stopListening()
            state = .paused
            if tone { speechManager.playEarcon(up: false) }
        } else if wakeMode && state == .listening {
            state = .standby
            if tone { speechManager.playEarcon(up: false) }
        }
    }

    /// Glasses button / touchpad / on-screen mic in standby: start listening now,
    /// fresh, and send whatever is said next (until a pause), no wake word needed.
    func talkPressed(_ source: String) {
        guard isLive else { return }
        print("[Session] Talk pressed (\(source))")
        if speechManager.isSpeaking { speechManager.stopSpeaking() }
        speechManager.playEarcon(up: true)
        armed = true
        startListening()
        scheduleDisarm(after: Self.buttonWindow)
    }

    /// Returns the text to send, or nil to ignore it and keep listening.
    /// Double press: turn the camera on and listen. The camera warms up while you talk.
    func lookPressed(_ source: String) {
        guard isLive else { return }
        if config.cameraOff {
            // Camera off means never, so a double press is just a press.
            print("[Session] Look pressed (\(source)) with the camera off; listening only")
            talkPressed(source)
            return
        }
        print("[Session] Look pressed (\(source))")
        lookRequested = true
        Task { await rayBanManager.startCamera() }
        // A double press may arrive right after its first press already started listening.
        if armed && speechManager.isListening {
            scheduleDisarm(after: Self.buttonWindow)
        } else {
            talkPressed(source)
        }
    }

    private func gate(_ text: String) -> String? {
        let stripped = WakeWord.strip(text, word: config.wakeWord)
        if buttonOnly { return armed ? (stripped ?? text) : nil }
        if !wakeMode { return stripped ?? text }
        if let rest = stripped {
            if rest.isEmpty {
                // Just the wake word: listen for the actual request.
                speechManager.playEarcon(up: true)
                arm(for: Self.buttonWindow)
                return nil
            }
            return rest
        }
        return armed ? text : nil
    }

    func startListening() {
        if speechManager.isSpeaking {
            speechManager.stopSpeaking()
        }
        if buttonOnly && !armed {
            // Voice note / paused mic: keep the mic itself alive, recognize nothing.
            speechManager.stopListening()
            speechManager.ensureMicRunning()
            state = .paused
            return
        }
        do {
            speechManager.contextualStrings = WakeWord.hints(config.wakeWord, language: config.languageCode)
            try speechManager.startListening()
            if micFailures > 0 { print("[Session] Mic back after \(micFailures) failed starts") }
            micFailures = 0
            state = (wakeMode && !armed) ? .standby : .listening
            errorMessage = nil
        } catch {
            micFailures += 1
            errorMessage = String(localized: "Mic: \(error.localizedDescription)")
            if micFailures == 1 || micFailures % 10 == 0 {
                print("[Session] Mic start failed (\(micFailures)x): \(error.localizedDescription); retrying")
            }
            // A stale engine keeps failing after the audio route changes while locked: rebuild it.
            if micFailures >= 3 { speechManager.rebuildAudioEngine() }
            if !micRetryPending {
                micRetryPending = true
                let delay = micFailures < 3 ? 1.0 : 2.5
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self else { return }
                    self.micRetryPending = false
                    if self.isLive && !self.speechManager.isListening && !self.speechManager.isSpeaking && !self.isProcessing {
                        self.startListening()
                    }
                }
            }
        }
    }

    /// Camera "always" keeps the glasses camera on; photo quality and the send pause follow Settings.
    func applyCameraSettings() {
        speechManager.setPauseThreshold(config.speechPauseThreshold)
        rayBanManager.keepCameraOn = config.cameraAlways
        rayBanManager.highQualityPhotos = config.highQualityPhotos
    }

    private func cameraModeChanged() {
        print("[Session] Camera mode: \(config.cameraMode)")
        lookRequested = false
        if config.cameraOff {
            lastLookAt = nil
            rayBanManager.stopCamera()
        }
    }

    private func setupBindings() {
        // When the glasses' audio link comes back, get the mic going again right away.
        NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.micFailures > 0, self.isLive,
                      !self.speechManager.isListening, !self.speechManager.isSpeaking, !self.isProcessing else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self, !self.speechManager.isListening else { return }
                    print("[Session] Audio route changed; retrying mic")
                    self.speechManager.rebuildAudioEngine()
                    self.startListening()
                }
            }
            .store(in: &cancellables)

        // Warm the camera up mid-sentence when you point at something ("this", "that lamp"),
        // instead of waiting for you to finish talking.
        speechManager.$transcribedText
            .receive(on: RunLoop.main)
            .sink { [weak self] partial in
                guard let self, !self.config.cameraOff, !self.rayBanManager.cameraOn, !partial.isEmpty,
                      HomeAssistantClient.pointsAtSomething(partial) else { return }
                // "C'est quoi ce titre ?" is about music: no need to open the camera.
                let said = WakeWord.strip(partial, word: self.config.wakeWord) ?? partial
                guard Intent.parse(said) == nil else { return }
                let addressed = !self.wakeMode || self.armed
                    || WakeWord.strip(partial, word: self.config.wakeWord) != nil
                guard addressed else { return }
                print("[Session] Pointing words heard, warming camera")
                Task { await self.rayBanManager.startCamera() }
            }
            .store(in: &cancellables)

        speechManager.$transcribedText
            .receive(on: RunLoop.main)
            .assign(to: &$currentTranscription)

        speechManager.onSpeechPause = { [weak self] text in
            Task { @MainActor in
                guard let self else { return }
                if let send = self.gate(text) {
                    self.armTimer?.invalidate()
                    self.armed = false
                    await self.handleUserSpeech(send)
                } else {
                    print("[Session] Heard, not sent (no wake word): \(FileLog.words(text.prefix(60)))")
                    self.startListening()
                }
            }
        }

        speechManager.onRecognitionEnded = { [weak self] in
            Task { @MainActor in
                guard let self, self.isLive, !self.isProcessing,
                      !self.speechManager.isSpeaking,
                      self.state == .standby || self.state == .listening else { return }
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !self.speechManager.isListening, !self.speechManager.isSpeaking else { return }
                self.startListening()
            }
        }

        rayBanManager.onLookPressed = { [weak self] source in
            Task { @MainActor in self?.lookPressed(source) }
        }
        rayBanManager.onTalkPressed = { [weak self] source in
            Task { @MainActor in self?.talkPressed(source) }
        }

        applyCameraSettings()

        NotificationCenter.default.publisher(for: .audioInterruptionBegan)
            .sink { [weak self] _ in
                self?.speechManager.shutdownMic()
                self?.speechManager.stopSpeaking()
                self?.state = .idle
            }
            .store(in: &cancellables)
    }

    // MARK: - Send Message

    func sendText(_ text: String) async {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        await handleUserSpeech(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func handleUserSpeech(_ text: String) async {
        guard !isProcessing else {
            print("[Session] Busy with the last request; dropped: \(FileLog.words(text))")
            return
        }
        isProcessing = true
        speechManager.playSentEarcon()
        // Safety net: never stay stuck "thinking" (lost reply, hung camera) and ignore the user.
        let requestId = UUID()
        currentRequestId = requestId
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) { [weak self] in
            guard let self, self.currentRequestId == requestId, self.isProcessing else { return }
            print("[Session] No reply after 45 s; unsticking")
            self.isProcessing = false
            self.state = .idle
            self.startListening()
        }

        let userMessage = TranscriptMessage(role: .user, text: text)
        transcript.append(userMessage)
        currentTranscription = ""
        state = .thinking
        errorMessage = nil

        // The answer to "Qu'est-ce que je note ?" or "Quelle tâche ?".
        if let asked = pending {
            pending = nil
            if Date().timeIntervalSince(asked.asked) < 30 {
                if ["annule", "non", "rien", "laisse tomber"].contains(text.lowercased().trimmingCharacters(in: .punctuationCharacters)) {
                    say("D'accord.")
                } else if case .capture(let kind) = asked.kind {
                    keep(kind, text: text, photo: nil)
                } else {
                    say(await startTask(text))
                }
                return
            }
        }
        // What the phone does itself: notes, music, trains, background tasks.
        if let intent = Intent.parse(text) {
            await run(intent)
            return
        }

        // A follow-up right after a picture, with the camera still on, gets one too
        // ("there, now you can see it").
        let recentLook = lastLookAt.map { Date().timeIntervalSince($0) < Self.lookFollowUpWindow } ?? false
        let followUpLook = recentLook && rayBanManager.cameraOn
        let wantsLook = !config.cameraOff
            && (lookRequested || config.cameraAlways || followUpLook || HomeAssistantClient.pointsAtSomething(text))
        lookRequested = false
        if wantsLook { lastLookAt = Date() }

        // Fast path: plain home commands go straight to Home Assistant.
        if !wantsLook, !HomeAssistantClient.needsVision(text), !HomeAssistantClient.isPersonalQuestion(text),
           config.homeAssistantFirst, let haURL = config.homeAssistantBaseURL,
           !HomeAssistantClient.needsVision(text) {
            let token = HomeAssistantToken.load()
            if !token.isEmpty,
               let result = await HomeAssistantClient(baseURL: haURL, token: token, language: config.languageCode).handle(text) {
                transcript.append(TranscriptMessage(role: .assistant, text: result.speech))
                bridge.logLocalExchange(heard: text, said: result.speech)
                lastReplyAsked = result.speech.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?")
                state = .speaking
                speechManager.speak(result.speech)
                observeSpeechCompletion()
                isProcessing = false
                return
            }
        }

        guard isConnected else {
            say("Le serveur est injoignable. Les notes, la musique et les trains marchent toujours.")
            return
        }

        // Vision modes were removed; the session's own instructions cover behavior.
        let fullText = text

        // Grab latest frame
        var image: Data?
        let source: String
        switch activeFrameSource {
        case .iPhone:
            image = cameraManager.consumeFrame()
            source = "iphone"
        case .rayBan:
            // Camera runs only on demand: a double press, or words like "this"/"that".
            image = wantsLook ? await rayBanManager.captureFrame() : nil
            source = "rayban"
        }
        if let image { showSentPhoto(image, for: userMessage.id) }

        if bridge.mode == .channel {
            // Channel mode: send via WebSocket or HTTP upload
            if let imageData = image, imageData.count > 100_000 {
                // Large images: use HTTP multipart (avoids base64 bloat)
                do {
                    try await bridge.uploadImage(text: fullText, image: imageData, source: source)
                } catch {
                    print("[Session] Upload error, falling back to WS: \(error)")
                    bridge.sendMessage(text: fullText, image: imageData, source: source)
                }
            } else {
                // Small images or text-only: send via WebSocket
                bridge.sendMessage(text: fullText, image: image, source: source)
            }
            print("[Session] Sent to channel: \(FileLog.words(text)) with \(image != nil ? "image" : "no image")")
            // Reply comes back via onReply callback — don't set isProcessing = false here

        } else {
            // Gateway mode: REST fallback
            do {
                let response = try await bridge.chatREST(text: fullText, images: image.map { [$0] } ?? [])
                transcript.append(TranscriptMessage(
                    role: .assistant,
                    text: response.text,
                    toolCalls: response.tool_calls
                ))
                state = .speaking
                speechManager.speak(response.text)
                observeSpeechCompletion()
            } catch {
                errorMessage = error.localizedDescription
                state = .idle
            }
            isProcessing = false
        }
    }

    // MARK: - Modules

    /// A reply made on the phone: shown in the journal and read aloud.
    private func say(_ text: String) {
        transcript.append(TranscriptMessage(role: .assistant, text: text))
        lastReplyAsked = text.hasSuffix("?")
        isProcessing = false
        state = .speaking
        speechManager.speak(text)
        observeSpeechCompletion()
    }

    private func run(_ intent: Intent) async {
        switch intent {
        case .note(let text), .idea(let text):
            let kind: Capture.Kind
            if case .idea = intent { kind = .idea } else { kind = .note }
            if text.isEmpty {
                pending = (.capture(kind), Date())
                say("Qu'est-ce que je note ?")
            } else {
                keep(kind, text: text, photo: nil)
            }
        case .photo(let caption):
            guard !config.cameraOff else { return say("La photo est désactivée.") }
            let image = activeFrameSource == .rayBan ? await rayBanManager.captureFrame() : cameraManager.consumeFrame()
            guard let image else { return say("Je n'ai pas pu prendre la photo.") }
            if let i = transcript.indices.last { showSentPhoto(image, for: transcript[i].id) }
            keep(.photo, text: caption, photo: image)
        case .task(let text):
            if text.isEmpty {
                pending = (.task, Date())
                say("Quelle tâche ?")
            } else {
                say(await startTask(text))
            }
        case .trains(let from, let toward):
            say(await trains.answer(from: from, toward: toward))
        case .play, .pause, .resume, .next, .previous, .like, .nowPlaying:
            say(await sona.perform(intent))
        }
    }

    private func keep(_ kind: Capture.Kind, text: String, photo: Data?) {
        do {
            try captures.add(kind, text: text, photo: photo)
        } catch {
            return say("Je n'ai pas pu l'enregistrer sur l'iPhone.")
        }
        let done = kind == .photo ? "Photo gardée." : "Noté."
        say(isConnected ? done : "\(done) Elle partira sur le serveur plus tard.")
        Task { await captures.send(to: server) }
    }

    /// Starts a cloud task through the server and returns what to say about it.
    func startTask(_ text: String) async -> String {
        do {
            let url = try await server.startTask(text)
            tasks.insert(LaunchedTask(text: text, url: url), at: 0)
            tasks = Array(tasks.prefix(30))
            LaunchedTask.save(tasks)
            return "C'est lancé. Le résultat sera sur claude.ai."
        } catch ArgosServer.Failure.notConfigured {
            return "Les tâches de fond ne sont pas encore réglées sur le serveur."
        } catch ArgosServer.Failure.unreachable {
            return "Le serveur est injoignable : la tâche n'est pas lancée."
        } catch {
            return "La tâche n'a pas pu être lancée."
        }
    }

    /// Once the server answers: send what was kept, and fetch Sona's address and the 3D model.
    func refreshFromServer() async {
        let server = server
        await captures.send(to: server)
        if let settings = try? await server.settings() {
            tasksReady = settings.tasks
            if let url = settings.sonaURL.flatMap({ URL(string: $0) }), url.scheme == "https" { sona.baseURL = url }
        }
        // A model already on the phone (downloaded, or put there by hand in Files) is kept.
        let own = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("glasses.usdz")
        if !FileManager.default.fileExists(atPath: own.path), let data = try? await server.model() {
            if (try? data.write(to: own, options: .atomic)) != nil { modelStamp += 1 }
        }
    }

    /// Show what Claude was sent: a thumbnail on the request, and briefly over the live preview.
    private func showSentPhoto(_ data: Data, for messageId: UUID) {
        guard let photo = UIImage(data: data) else { return }
        if let i = transcript.firstIndex(where: { $0.id == messageId }) { transcript[i].photo = photo }
        photoFlash = photo
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            if self?.photoFlash === photo { self?.photoFlash = nil }
        }
    }

    private func observeSpeechCompletion() {
        speechManager.$isSpeaking
            .dropFirst()
            .filter { !$0 }
            .first()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.isLive, self.state == .speaking else { return }
                self.startListening(followUp: true)
            }
            .store(in: &cancellables)
    }

    func resetConversation() async {
        transcript.removeAll()
        bridge.resetConversation()
        errorMessage = nil
    }
}

/// A background task started on the server, and where to read its result.
struct LaunchedTask: Codable, Identifiable {
    var id = UUID()
    var text: String
    var url: String
    var date = Date()

    static func load() -> [LaunchedTask] {
        UserDefaults.standard.data(forKey: "tasks").flatMap { try? JSONDecoder().decode([LaunchedTask].self, from: $0) } ?? []
    }

    static func save(_ tasks: [LaunchedTask]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(tasks), forKey: "tasks")
    }
}
