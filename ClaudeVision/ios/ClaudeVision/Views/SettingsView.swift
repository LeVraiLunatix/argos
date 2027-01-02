import SwiftUI

struct SettingsView: View {
    @Binding var config: ClaudeConfig
    let isConnected: Bool
    let frameSourceStatus: FrameSourceStatus
    let rayBanManager: RayBanManager
    let onConnect: () -> Void
    let onConnectGlasses: () -> Void
    var onPreviewVoice: (() -> Void)? = nil
    @State private var testResult: String?
    @State private var isTesting = false
    @State private var showRayBanInstructions = false
    @State private var haToken: String = HomeAssistantToken.load()
    @State private var haTestResult: String?
    @State private var haVoices: [(id: String, name: String)] = []
    @AppStorage("logSpeech") private var logSpeech = false

    private let accentColor = Theme.blue

    var body: some View {
        NavigationStack {
            List {
                // -- Connection Status --
                connectionStatusSection

                // -- Server Settings --
                serverSection

                // -- Meta Ray-Ban Glasses --
                rayBanSection

                // -- Voice & Speech --
                voiceSection

                // -- Optional: smart home --
                homeAssistantSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.large)
            .tint(accentColor)
            .sheet(isPresented: $showRayBanInstructions) {
                RayBanInstructionsView()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        onConnect()
                    } label: {
                        Text("Connect")
                            .fontWeight(.semibold)
                    }
                }
            }
        }
    }

    // MARK: - Connection Status

    private var connectionStatusSection: some View {
        Section {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isConnected ? .green.opacity(0.15) : .red.opacity(0.15))
                        .frame(width: 36, height: 36)
                    Image(systemName: isConnected ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(isConnected ? .green : .red)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(isConnected ? "Connected" : "Disconnected")
                        .font(.headline)
                    Text(isConnected ? "Gateway is reachable" : "Tap Connect to establish a session")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Circle()
                    .fill(isConnected ? .green : .red)
                    .frame(width: 10, height: 10)
                    .shadow(color: isConnected ? .green.opacity(0.5) : .clear, radius: 4)
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - Server Settings

    private var serverSection: some View {
        Section {
            HStack(spacing: 14) {
                settingIcon("server.rack", color: .blue)
                Text("Host")
                Spacer()
                TextField("your-server.tailnet.ts.net", text: $config.gatewayHost)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 14) {
                settingIcon("globe", color: .blue)
                Text("Away Host")
                Spacer()
                TextField("Optional: another address", text: $config.awayHost)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 14) {
                settingIcon("number", color: .blue)
                Text("Port")
                Spacer()
                TextField("18790", text: Binding(
                    get: { String(config.gatewayPort) },
                    set: { config.gatewayPort = Int($0) ?? 18790 }
                ))
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numberPad)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 14) {
                settingIcon("key.fill", color: .blue)
                Text("Channel Token")
                Spacer()
                SecureField("paste token", text: $config.channelToken)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            // Test Connection Button
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                testConnection()
            } label: {
                HStack(spacing: 14) {
                    settingIcon("bolt.horizontal.circle.fill", color: accentColor)

                    Text("Test Connection")
                        .foregroundStyle(.primary)

                    Spacer()

                    if isTesting {
                        ProgressView()
                            .tint(accentColor)
                    } else if let result = testResult {
                        HStack(spacing: 4) {
                            Image(systemName: result.contains("OK") ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(result.contains("OK") ? .green : .red)
                            Text(result)
                                .font(.caption)
                                .foregroundStyle(result.contains("OK") ? .green : .red)
                        }
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        } header: {
            Label("Gateway Connection", systemImage: "network")
                .textCase(nil)
                .font(.subheadline.weight(.semibold))
        }
    }

    // MARK: - Home Assistant

    private var homeAssistantSection: some View {
        Section {
            HStack(spacing: 14) {
                settingIcon("house.fill", color: .orange)
                Text("Address")
                Spacer()
                TextField("server.tailnet.ts.net:8123", text: $config.homeAssistantURL)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 14) {
                settingIcon("key.fill", color: .orange)
                Text("Access Token")
                Spacer()
                SecureField("long-lived token", text: $haToken)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: haToken) { _, newValue in HomeAssistantToken.save(newValue) }
            }

            HStack(spacing: 14) {
                settingIcon("waveform", color: .orange)
                Picker("Voice", selection: $config.homeAssistantVoice) {
                    Text("iPhone / ElevenLabs").tag("")
                    ForEach(haVoices, id: \.id) { v in Text(v.name).tag(v.id) }
                    if !config.homeAssistantVoice.isEmpty && !haVoices.contains(where: { $0.id == config.homeAssistantVoice }) {
                        Text(config.homeAssistantVoice).tag(config.homeAssistantVoice)
                    }
                }
            }
            .task(id: config.homeAssistantURL + haToken) { await loadHAVoices() }

            Toggle(isOn: $config.homeAssistantFirst) {
                HStack(spacing: 14) {
                    settingIcon("bolt.fill", color: .orange)
                    Text("Try Home Assistant first")
                }
            }

            Button {
                testHomeAssistant()
            } label: {
                HStack(spacing: 14) {
                    settingIcon("checkmark.seal.fill", color: .orange)
                    Text("Test Home Assistant").foregroundStyle(.primary)
                    Spacer()
                    if let r = haTestResult {
                        Text(r).font(.caption).foregroundStyle(r.hasPrefix("OK") ? .green : .red)
                    }
                }
            }
        } header: {
            Label("Home Assistant", systemImage: "house")
                .textCase(nil)
                .font(.subheadline.weight(.semibold))
        }
    }

    /// Lists Home Assistant's speech engines (tts.* entities) for the Voice picker.
    private func loadHAVoices() async {
        guard let base = config.homeAssistantBaseURL, !haToken.isEmpty else { haVoices = []; return }
        var req = URLRequest(url: base.appendingPathComponent("api/states"))
        req.timeoutInterval = 5
        req.setValue("Bearer \(haToken.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let states = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        haVoices = states.compactMap { st in
            guard let id = st["entity_id"] as? String, id.hasPrefix("tts.") else { return nil }
            let name = (st["attributes"] as? [String: Any])?["friendly_name"] as? String ?? id
            return (id, name)
        }.sorted { $0.name < $1.name }
    }

    private func testHomeAssistant() {
        haTestResult = "…"
        Task {
            guard let base = config.homeAssistantBaseURL, !haToken.isEmpty else {
                haTestResult = String(localized: "Add address and token")
                return
            }
            var req = URLRequest(url: base.appendingPathComponent("api/"))
            req.timeoutInterval = 5
            req.setValue("Bearer \(haToken.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
            do {
                let (_, resp) = try await URLSession.shared.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                haTestResult = code == 200 ? "OK" : (code == 401 ? String(localized: "Token rejected") : "HTTP \(code)")
            } catch {
                haTestResult = String(localized: "Can't reach it")
            }
        }
    }

    // MARK: - Ray-Ban Section

    private var cameraModeDetail: LocalizedStringKey {
        switch config.cameraMode {
        case "always": return "Every question gets a photo. Faster; uses more battery and the glasses' light stays on."
        case "off": return "Claude never takes pictures, not even on a double press."
        default: return "Looks when you ask (“what's this?”, “look”) or double-press, then turns off."
        }
    }

    private var rayBanSection: some View {
        Section {
            HStack(spacing: 14) {
                settingIcon("eye", color: .red)
                Picker(selection: $config.cameraMode) {
                    Text("Auto").tag("auto")
                    Text("Always").tag("always")
                    Text("Off").tag("off")
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Camera")
                        Text(cameraModeDetail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Toggle(isOn: $config.thinkingSound) {
                HStack(spacing: 14) {
                    settingIcon("ellipsis.bubble", color: .red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sound while thinking")
                        Text("A soft pulse in the glasses until Claude answers")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Toggle(isOn: $logSpeech) {
                HStack(spacing: 14) {
                    settingIcon("doc.text", color: .red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Log what is said")
                        Text("For troubleshooting: writes what you and Argos say to the log in Files")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Toggle(isOn: $config.highQualityPhotos) {
                HStack(spacing: 14) {
                    settingIcon("camera.aperture", color: .red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("High-quality photos")
                        Text("A real photo from the glasses, sharper; takes a bit longer")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            // Device row
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(accentColor.opacity(0.15))
                        .frame(width: 36, height: 36)
                    Image(systemName: "eyeglasses")
                        .font(.system(size: 18))
                        .foregroundStyle(accentColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(rayBanManager.glassesName)
                        .font(.body)
                    Text("Stream: \(frameSourceStatus.label)")
                        .font(.caption)
                        .foregroundStyle(frameSourceStatus.isConnected ? .green : accentColor)
                }

                Spacer()

                if rayBanManager.hasActiveDevice {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text("Paired")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }
            }
            .padding(.vertical, 2)

            // Registration status
            HStack(spacing: 14) {
                settingIcon("person.badge.key", color: .mint)
                Text("Registration")
                Spacer()
                Text(rayBanManager.isRegistered ? "Registered" : "Not Registered")
                    .font(.subheadline)
                    .foregroundStyle(rayBanManager.isRegistered ? .green : accentColor)
            }

            // Connect button
            if !rayBanManager.isRegistered {
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    onConnectGlasses()
                } label: {
                    HStack(spacing: 14) {
                        settingIcon("link.circle.fill", color: accentColor)
                        Text("Connect Glasses via Meta AI")
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "arrow.up.right.square")
                            .font(.subheadline)
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            // Setup instructions
            Button {
                showRayBanInstructions = true
            } label: {
                HStack(spacing: 14) {
                    settingIcon("book.closed.fill", color: .indigo)
                    Text("Setup Instructions")
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
        } header: {
            Label("Meta Ray-Ban Glasses", systemImage: "eyeglasses")
                .textCase(nil)
                .font(.subheadline.weight(.semibold))
        }
    }

    // MARK: - Voice Section

    private var voiceSection: some View {
        Section {
            HStack(spacing: 14) {
                settingIcon("globe", color: .green)
                Picker("Speech Language", selection: $config.language) {
                    ForEach(ClaudeConfig.supportedLanguages, id: \.id) { lang in
                        Text(lang.name).tag(lang.id)
                    }
                }
            }

            HStack(spacing: 14) {
                settingIcon("ear", color: .green)
                Picker("Listen", selection: $config.listenMode) {
                    Text("Wake Word").tag("wake")
                    Text("Always").tag("always")
                    Text("Button only").tag("manual")
                }
            }

            if config.listenMode == "wake" {
                HStack(spacing: 14) {
                    settingIcon("text.bubble", color: .green)
                    Text("Wake Word")
                    Spacer()
                    TextField("Argos", text: $config.wakeWord)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    settingIcon("waveform", color: .green)
                    Text("Pause Threshold")
                    Spacer()
                    Text("\(config.speechPauseThreshold, specifier: "%.1f")s")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: $config.speechPauseThreshold, in: 0.5...3.0, step: 0.5)
                    .tint(accentColor)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    settingIcon("gauge.with.dots.needle.67percent", color: .green)
                    Text("Speaking Speed")
                    Spacer()
                    Group {
                        if abs(config.speechRate - 1) < 0.05 {
                            Text("Normal")
                        } else {
                            Text(verbatim: config.speechRate.formatted(.number.precision(.fractionLength(1))) + "×")
                        }
                    }
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                Slider(value: $config.speechRate, in: 0.7...1.5, step: 0.1) {
                    Text("Speaking Speed")
                } minimumValueLabel: {
                    Image(systemName: "tortoise").foregroundStyle(.secondary)
                } maximumValueLabel: {
                    Image(systemName: "hare").foregroundStyle(.secondary)
                } onEditingChanged: { editing in
                    // Let go of the slider to hear the new speed.
                    if !editing { onPreviewVoice?() }
                }
                .tint(accentColor)
            }

            HStack(spacing: 14) {
                settingIcon("speaker.wave.3.fill", color: .green)
                Text("TTS Provider")
                Spacer()
                Text(config.homeAssistantVoice.isEmpty ? "iPhone" : "Home Assistant")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.fill.tertiary, in: Capsule())
            }
        } header: {
            Label("Voice & Speech", systemImage: "mic.circle")
                .textCase(nil)
                .font(.subheadline.weight(.semibold))
        } footer: {
            // Tips for Spanish speech, so they follow the speech language, not the UI language.
            if config.isSpanish {
                Text("Say “Oye Claude”. For a more natural voice, download an enhanced Spanish voice in Settings → Accessibility → Spoken Content → Voices → Spanish.")
            }
        }
    }

    // MARK: - Helpers

    private func settingIcon(_ name: String, color: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(color.opacity(0.15))
                .frame(width: 30, height: 30)
            Image(systemName: name)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(color)
        }
    }

    private func testConnection() {
        isTesting = true
        testResult = nil

        Task {
            do {
                let bridge = ClaudeBridge(config: config)
                let health = try await bridge.checkHealth()
                let route = bridge.activeRoute == "away"
                    ? String(localized: "away", comment: "Connection route: the away host (e.g. Tailscale)")
                    : String(localized: "home", comment: "Connection route: the home host (local network)")
                // Keep the "OK" prefix: the result's color depends on it.
                testResult = "OK (\(health.status), \(route))"
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch {
                testResult = String(localized: "Failed")
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
            isTesting = false
        }
    }
}

// MARK: - Ray-Ban Setup Instructions Sheet

struct RayBanInstructionsView: View {
    @Environment(\.dismiss) private var dismiss
    private let accentColor = Color(red: 232/255, green: 123/255, blue: 53/255)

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
                                .font(.title2.bold())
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
                    .foregroundStyle(.white)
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
