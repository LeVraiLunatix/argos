import SwiftUI

struct RootView: View {
    @StateObject private var session = SessionViewModel()
    // The launch argument "-tab journal" picks the screen (used for the CI screenshots).
    @State private var tab = UserDefaults.standard.string(forKey: "tab") ?? ""
    @State private var asking = UserDefaults.standard.string(forKey: "tab") == "ask"
    @State private var hasRequestedPermissions = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var modulePath = Module(rawValue: UserDefaults.standard.string(forKey: "module") ?? "").map { [$0] } ?? []

    var body: some View {
        TabView(selection: $tab) {
            Tab("Accueil", systemImage: "house", value: "") {
                HomeView(session: session, glasses: session.rayBanManager,
                         onAsk: { asking = true }, onOpen: { modulePath = [$0]; tab = "modules" })
            }
            Tab("Journal", systemImage: "book", value: "journal") {
                JournalView(session: session, captures: session.captures)
            }
            Tab("Modules", systemImage: "square.grid.2x2", value: "modules") {
                ModulesView(session: session, sona: session.sona, trains: session.trains, path: $modulePath)
            }
            Tab("Réglages", systemImage: "slider.horizontal.3", value: "settings") {
                SettingsView(
                    config: $session.config,
                    isConnected: session.isConnected,
                    frameSourceStatus: session.frameSourceStatus,
                    rayBanManager: session.rayBanManager,
                    onConnect: { Task { await session.connect() } },
                    onConnectGlasses: { Task { await session.connectGlasses() } },
                    onPreviewVoice: { session.previewVoice() }
                )
            }
        }
        .tint(Theme.blue)
        // Live Vision is always announced, on every screen, with its way out.
        .safeAreaInset(edge: .top) {
            if session.liveVision { LiveVisionBanner(session: session) }
        }
        .scrollDismissesKeyboard(.immediately)
        .onAppear { KeyboardDismisser.shared.install() }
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
        .onChange(of: scenePhase) { _, phase in if phase == .active { session.resume() } }
        .onReceive(AppRouter.shared.$ask) { ask in
            guard ask else { return }
            AppRouter.shared.ask = false
            asking = true
            session.talkPressed("siri")
        }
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

/// A tap outside a text field closes the keyboard, on every screen and sheet. The number
/// pad and the multiline fields have no key that does it.
private final class KeyboardDismisser: NSObject, UIGestureRecognizerDelegate {
    static let shared = KeyboardDismisser()
    private var installed = false

    func install() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard !installed, let window = scenes.flatMap(\.windows).first else { return }
        installed = true
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.cancelsTouchesInView = false // buttons still get the tap
        tap.delegate = self
        window.addGestureRecognizer(tap)
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) { tap.view?.endEditing(true) }

    // A tap in a field moves its cursor; it must not close the keyboard.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !sequence(first: touch.view, next: { $0?.superview }).contains { $0 is UITextInput }
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

/// What was said since the app opened, then what was kept.
struct JournalView: View {
    @ObservedObject var session: SessionViewModel
    @ObservedObject var captures: CaptureStore

    var body: some View {
        Screen(title: "Journal") {
            if session.transcript.isEmpty && captures.items.isEmpty {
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
            if !captures.items.isEmpty {
                Text("Gardé").font(.serif(.title2)).padding(.top, 10).accessibilityAddTraits(.isHeader)
                ForEach(captures.items.suffix(10).reversed()) { capture in
                    CaptureCard(capture: capture, photo: captures.photoURL(capture))
                }
            }
        }
    }
}
