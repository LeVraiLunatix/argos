import SwiftUI

/// Talking with Argos: the eye, the last exchange, the photo sent, and the mic.
struct AssistantView: View {
    @ObservedObject var session: SessionViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var typed = ""
    @State private var breathing = false

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 30, height: 30) }
                    .buttonStyle(.glass)
                    .accessibilityLabel("Fermer")
            }

            ScrollView {
                VStack(spacing: 18) {
                    ArgosEye(size: 150)
                        .scaleEffect(breathing ? 1.05 : 1)
                        .accessibilityHidden(true)
                    Text(stateText).font(.subheadline).foregroundStyle(Theme.soft)

                    if let heard {
                        Text("« \(heard) »").foregroundStyle(Theme.soft).multilineTextAlignment(.center)
                    }
                    picture
                    if let reply {
                        Text(reply).font(.serif(.title2)).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let error = session.errorMessage {
                        Text(error).font(.subheadline).foregroundStyle(Theme.warn)
                    }
                }
                .frame(maxWidth: .infinity)
            }

            HStack(spacing: 10) {
                TextField("Écrire à Argos", text: $typed, axis: .vertical)
                    .lineLimit(1...3)
                    .onSubmit(send)
                if !typed.isEmpty {
                    Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                        .accessibilityLabel("Envoyer")
                }
            }
            .padding(14)
            .card(24)

            controls
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 10)
        .background(PaperBackground())
        .foregroundStyle(Theme.ink)
        .tint(Theme.blue)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: session.state, initial: true) { _, state in
            let busy = state == .listening || state == .thinking || state == .speaking
            withAnimation(busy && !reduceMotion ? .easeInOut(duration: 1.2).repeatForever() : .default) {
                breathing = busy && !reduceMotion
            }
        }
    }

    private var heard: String? {
        session.currentTranscription.isEmpty
            ? session.transcript.last { $0.role == .user }?.text
            : session.currentTranscription
    }

    /// The answer to the last question, once it has arrived.
    private var reply: String? {
        guard session.currentTranscription.isEmpty, let last = session.transcript.last, last.role == .assistant else { return nil }
        return last.text
    }

    @ViewBuilder
    private var picture: some View {
        if let photo = session.photoFlash ?? session.transcript.last(where: { $0.role == .user })?.photo {
            Image(uiImage: photo)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 240)
                .clipShape(.rect(cornerRadius: 24))
                .accessibilityLabel("Photo envoyée")
        } else if session.glassesCameraOn, let frame = session.rayBanFrame {
            Image(uiImage: frame)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 240)
                .clipShape(.rect(cornerRadius: 24))
                .accessibilityLabel("Vue des lunettes")
        }
    }

    private var controls: some View {
        HStack {
            Menu {
                Picker("Écoute", selection: $session.config.listenMode) {
                    Text("Mot d'activation").tag("wake")
                    Text("Toujours").tag("always")
                    Text("Bouton seul").tag("manual")
                }
            } label: {
                Image(systemName: "ear").frame(width: 30, height: 30)
            }
            .buttonStyle(.glass)
            .accessibilityLabel("Écoute")

            Spacer()

            Button(action: mic) {
                Image(systemName: micIcon)
                    .font(.title)
                    .foregroundStyle(Theme.onBlue)
                    .frame(width: 74, height: 74)
                    .glassEffect(.regular.tint(Theme.blue).interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(session.state == .speaking ? "Interrompre" : "Parler")

            Spacer()

            Menu {
                Picker("Photo", selection: $session.config.cameraMode) {
                    Text("Quand je demande").tag("auto")
                    Text("Toujours").tag("always")
                    Text("Jamais").tag("off")
                }
            } label: {
                Image(systemName: session.config.cameraOff ? "eye.slash" : "eye").frame(width: 30, height: 30)
            }
            .buttonStyle(.glass)
            .accessibilityLabel("Photo")
        }
    }

    private var micIcon: String {
        switch session.state {
        case .disconnected: return "wifi.slash"
        case .speaking: return "stop.fill"
        case .thinking: return "ellipsis"
        case .listening: return "mic.fill"
        default: return "mic"
        }
    }

    private var stateText: String {
        switch session.state {
        case .disconnected: return "Serveur injoignable. Touche le bouton pour réessayer ; les notes, Sona et les trains marchent sans lui."
        case .idle: return "Prêt"
        case .standby: return "En attente du mot d'activation"
        case .listening: return "Argos t'écoute"
        case .thinking: return "Argos réfléchit"
        case .speaking: return "Argos répond"
        case .paused: return "Touche pour parler"
        }
    }

    private func mic() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if session.state == .speaking {
            session.interruptSpeaking()
        } else if session.isLive {
            session.micButtonTapped()
        } else {
            Task { await session.connect() }
        }
    }

    private func send() {
        let text = typed
        typed = ""
        Task { await session.sendText(text) }
    }
}
