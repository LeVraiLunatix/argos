import SwiftUI

struct RootView: View {
    @StateObject private var session = SessionViewModel()
    // The launch argument "-tab journal" picks the screen (used for the CI screenshots).
    @State private var tab = UserDefaults.standard.string(forKey: "tab") ?? ""
    @State private var asking = UserDefaults.standard.string(forKey: "tab") == "ask"
    @State private var hasRequestedPermissions = false

    var body: some View {
        TabView(selection: $tab) {
            Tab("Accueil", systemImage: "house", value: "") {
                HomeView(session: session, glasses: session.rayBanManager,
                         onAsk: { asking = true }, onModules: { tab = "modules" })
            }
            Tab("Journal", systemImage: "book", value: "journal") {
                JournalView(session: session)
            }
            Tab("Modules", systemImage: "square.grid.2x2", value: "modules") {
                ModulesView()
            }
            Tab("Réglages", systemImage: "slider.horizontal.3", value: "settings") {
                SettingsView(
                    config: $session.config,
                    activeFrameSource: $session.activeFrameSource,
                    isConnected: session.isConnected,
                    frameSourceStatus: session.frameSourceStatus,
                    rayBanManager: session.rayBanManager,
                    modeManager: session.modeManager,
                    onConnect: { Task { await session.connect() } },
                    onConnectGlasses: { Task { await session.connectGlasses() } },
                    onPreviewVoice: { session.previewVoice() }
                )
            }
        }
        .tint(Theme.blue)
        .fullScreenCover(isPresented: $asking) {
            AssistantView(session: session)
        }
        .alert(
            "Se connecter à ce serveur ?",
            isPresented: Binding(get: { session.pendingSetup != nil },
                                 set: { if !$0 { session.pendingSetup = nil } }),
            presenting: session.pendingSetup
        ) { _ in
            Button("Se connecter") { session.applyPendingSetup() }
            Button("Annuler", role: .cancel) { session.pendingSetup = nil }
        } message: { link in
            Text("Argos enverra à \(link.host):\(String(link.port)) ce que tu dis et ce que voient les lunettes. N'accepte qu'un lien de ton propre serveur.")
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .task {
            // No microphone to ask for in the simulator: the prompt would hide the screenshots.
            #if !targetEnvironment(simulator)
            guard !hasRequestedPermissions else { return }
            hasRequestedPermissions = true
            if await session.speechManager.requestAuthorization() {
                await session.connect()
            }
            #endif
        }
    }
}

/// What was said since the app opened. Notes and history kept on the server come with the capture module.
struct JournalView: View {
    @ObservedObject var session: SessionViewModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text("Journal").font(.serif(.largeTitle)).accessibilityAddTraits(.isHeader)
                if session.transcript.isEmpty {
                    Text("Rien pour l'instant.").foregroundStyle(Theme.soft)
                }
                ForEach(session.transcript.reversed()) { message in
                    VStack(alignment: .leading, spacing: 5) {
                        Text("\(message.timestamp.formatted(date: .omitted, time: .shortened)) · \(message.role == .user ? "Toi" : "Argos")")
                            .font(.caption).foregroundStyle(Theme.soft)
                        Text(message.text)
                        if let photo = message.photo {
                            Image(uiImage: photo).resizable().scaledToFit().frame(maxHeight: 160).clipShape(.rect(cornerRadius: 14))
                                .accessibilityLabel("Photo envoyée")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .card()
                }
            }
            .padding(22)
        }
        .background(PaperBackground())
        .foregroundStyle(Theme.ink)
    }
}

struct ModulesView: View {
    private let modules = [
        ("Assistant", "Voix et photo · serveur requis", true),
        ("Capture", "Notes, idées, photos", false),
        ("« Dis Argos »", "À voix haute ou avec le bouton", true),
        ("Sona", "Lancer et liker un titre", false),
        ("Transports", "Prochains trains en Île-de-France", false),
        ("Tâches de fond", "Ce qui peut attendre", false),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Modules").font(.serif(.largeTitle)).accessibilityAddTraits(.isHeader)
                ForEach(modules, id: \.0) { name, detail, ready in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name).font(.headline)
                            Text(detail).font(.footnote).foregroundStyle(Theme.soft)
                        }
                        Spacer()
                        Text(ready ? "Actif" : "À venir")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(ready ? Theme.blue : Theme.soft)
                    }
                    .padding(16)
                    .card()
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(22)
        }
        .background(PaperBackground())
        .foregroundStyle(Theme.ink)
    }
}
