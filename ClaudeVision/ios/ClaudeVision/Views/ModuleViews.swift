import SwiftUI

enum Module: String, Hashable, CaseIterable {
    case capture, sona, trains, tasks, ai

    var name: String {
        switch self {
        case .capture: return "Capture"
        case .sona: return "Sona"
        case .trains: return "Transports"
        case .tasks: return "Tâches de fond"
        case .ai: return "Intelligence"
        }
    }
}

struct ModulesView: View {
    @ObservedObject var session: SessionViewModel
    @ObservedObject var sona: SonaClient
    @ObservedObject var trains: TrainClient
    @Binding var path: [Module]

    var body: some View {
        NavigationStack(path: $path) {
            Screen(title: "Modules") {
                row("Assistant", "Voix et photo · serveur requis", status: session.isConnected ? "Actif" : "Injoignable",
                    ready: session.isConnected)
                link(.capture, "Notes, idées, photos · marche sans serveur", status: "Actif", ready: true)
                link(.ai, "Budget, profils, dépenses · serveur requis",
                     status: session.usage.map { $0.usesAPI ? "\(UsageReport.dollars($0.stats.spentUSD))" : "Gratuit" } ?? "Inconnu",
                     ready: session.usage != nil)
                row("« Dis Argos »", "À voix haute ou avec le bouton", status: "Actif", ready: true)
                link(.sona, "Lancer et aimer un titre", status: sona.signedIn ? "Actif" : "À connecter", ready: sona.signedIn)
                link(.trains, "Prochains trains en Île-de-France", status: trains.hasKey ? "Actif" : "Clé à ajouter", ready: trains.hasKey)
                link(.tasks, "Ce qui peut attendre · serveur requis",
                     status: session.tasksReady == true ? "Actif" : session.tasksReady == false ? "À régler" : "Inconnu",
                     ready: session.tasksReady == true)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Module.self) { module in
                switch module {
                case .capture: CaptureView(session: session, captures: session.captures)
                case .sona: SonaView(sona: sona)
                case .trains: TrainsView(trains: trains)
                case .tasks: TasksView(session: session)
                case .ai: IntelligenceView(session: session)
                }
            }
        }
    }

    private func link(_ module: Module, _ detail: String, status: String, ready: Bool) -> some View {
        NavigationLink(value: module) { row(module.name, detail, status: status, ready: ready) }
            .buttonStyle(.plain)
    }

    private func row(_ name: String, _ detail: String, status: String, ready: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.headline)
                Text(detail).font(.footnote).foregroundStyle(Theme.soft)
            }
            Spacer()
            Text(status)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(ready ? Theme.blue : Theme.soft)
        }
        .padding(16)
        .card()
        .accessibilityElement(children: .combine)
    }
}

/// Paper, a serif title and a column of cards: every screen of the app.
struct Screen<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.serif(.largeTitle)).accessibilityAddTraits(.isHeader)
                content
            }
            // Without it a screen with little text is only as wide as that text.
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(22)
        }
        .background(PaperBackground())
        .foregroundStyle(Theme.ink)
        .tint(Theme.blue)
        .scrollDismissesKeyboard(.interactively)
    }
}

private struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.subheadline).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
    }
}

private struct PrimaryButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Text(title).frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .foregroundStyle(Theme.onBlue)
        .controlSize(.large)
    }
}

// MARK: - Capture

struct CaptureView: View {
    @ObservedObject var session: SessionViewModel
    @ObservedObject var captures: CaptureStore
    @State private var typed = ""
    @State private var failed = false

    var body: some View {
        Screen(title: "Capture") {
            Hint("Dis « Argos, note… », « idée… » ou « prends une photo ». Tout reste sur l'iPhone, puis part sur ton serveur dès qu'il répond.")
            TextField("Écrire une note", text: $typed, axis: .vertical)
                .lineLimit(1...4)
                .padding(16)
                .card()
            if !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                PrimaryButton(title: "Garder la note", action: keep)
            }
            if failed { Text("La note n'a pas pu être enregistrée.").foregroundStyle(Theme.warn) }
            if captures.items.isEmpty { Hint("Rien de gardé pour l'instant.") }
            ForEach(captures.items.reversed()) { capture in
                CaptureCard(capture: capture, photo: captures.photoURL(capture))
                    .contextMenu {
                        Button("Supprimer de l'iPhone", systemImage: "trash", role: .destructive) { captures.delete(capture) }
                    }
            }
        }
        .task { await session.refreshFromServer() }
    }

    private func keep() {
        do {
            try captures.add(.note, text: typed.trimmingCharacters(in: .whitespacesAndNewlines), photo: nil)
            typed = ""
            failed = false
            Task { await session.refreshFromServer() }
        } catch {
            failed = true
        }
    }
}

struct CaptureCard: View {
    let capture: Capture
    let photo: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(capture.title) · \(capture.date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(Theme.soft)
                Spacer()
                Text(capture.sent ? "Sur le serveur" : "Sur l'iPhone")
                    .font(.caption).foregroundStyle(capture.sent ? Theme.blue : Theme.warn)
            }
            if !capture.text.isEmpty { Text(capture.text) }
            if let photo, let image = UIImage(contentsOfFile: photo.path) {
                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 180).clipShape(.rect(cornerRadius: 14))
                    .accessibilityLabel("Photo gardée")
            }
            // To Drivecord, Files, Messages… through the iOS share sheet.
            Group {
                if let photo { ShareLink(item: photo) } else { ShareLink(item: capture.text) }
            }
            .font(.footnote)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .card()
    }
}

// MARK: - Sona

struct SonaView: View {
    @ObservedObject var sona: SonaClient
    @State private var said = ""
    @State private var busy = false

    var body: some View {
        Screen(title: "Sona") {
            if sona.signedIn {
                Hint("Dis « Argos, joue… », « pause », « titre suivant », « j'aime cette chanson » ou « c'est quoi ce titre ». Sona doit être ouvert sur un de tes appareils.")
                HStack(spacing: 10) {
                    control("backward.fill", "Titre précédent", .previous)
                    control("pause.fill", "Pause", .pause)
                    control("play.fill", "Reprendre", .resume)
                    control("forward.fill", "Titre suivant", .next)
                    control("heart", "J'aime", .like)
                }
                PrimaryButton(title: "Qu'est-ce qui joue ?") { run(.nowPlaying) }
                if busy { ProgressView() }
                if !said.isEmpty { Text(said).padding(16).frame(maxWidth: .infinity, alignment: .leading).card() }
                Button("Déconnecter Sona", role: .destructive) { sona.signOut() }
                    .padding(.top, 14)
            } else {
                Hint("Argos se connecte comme une télé : un code s'ouvre dans Sona, tu l'autorises avec ton compte. Aucun mot de passe à taper ici.")
                if let code = sona.userCode {
                    VStack(spacing: 6) {
                        Text(code).font(.system(.largeTitle, design: .monospaced))
                        Hint("Autorise ce code, puis reviens ici.")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(16)
                    .card()
                } else {
                    PrimaryButton(title: "Connecter Sona", action: signIn)
                }
                if !said.isEmpty { Text(said).foregroundStyle(Theme.warn) }
            }
        }
    }

    private func control(_ icon: String, _ label: String, _ intent: Intent) -> some View {
        Button { run(intent) } label: {
            Image(systemName: icon).frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.glass)
        .accessibilityLabel(label)
        .disabled(busy)
    }

    private func run(_ intent: Intent) {
        busy = true
        Task {
            said = await sona.perform(intent)
            busy = false
        }
    }

    private func signIn() {
        said = ""
        Task {
            do { try await sona.signIn { UIApplication.shared.open($0) } }
            catch { said = error.localizedDescription }
        }
    }
}

// MARK: - Transports

struct TrainsView: View {
    @ObservedObject var trains: TrainClient
    @State private var key = ""
    @State private var query = ""
    @State private var stations: [Station] = []
    @State private var departures: [Departure] = []
    @State private var message = ""
    @State private var busy = false

    var body: some View {
        Screen(title: "Transports") {
            if !trains.hasKey {
                Hint("Les horaires viennent d'Île-de-France Mobilités. Crée un compte gratuit sur PRIM, copie ta clé (« jeton d'authentification ») et colle-la ici. Elle reste dans le trousseau de l'iPhone.")
                Link("Ouvrir prim.iledefrance-mobilites.fr", destination: URL(string: "https://prim.iledefrance-mobilites.fr")!)
                SecureField("Clé PRIM", text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(16)
                    .card()
                PrimaryButton(title: "Enregistrer la clé") {
                    trains.setKey(key)
                    key = ""
                }
            }
            if let home = trains.home {
                Text("Ta gare : \(home.name)").font(.headline).padding(.top, 8)
                PrimaryButton(title: "Prochains trains", action: load)
            }
            Hint("Dis « Argos, prochain train à Meaux » ou « prochain train pour Paris » depuis ta gare.")
            TextField(trains.home == nil ? "Chercher ta gare" : "Changer de gare", text: $query)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit(search)
                .padding(16)
                .card()
            ForEach(stations) { station in
                Button {
                    trains.home = station
                    stations = []
                    query = ""
                    departures = []
                } label: {
                    Text("\(station.name) · \(station.town)").frame(maxWidth: .infinity, alignment: .leading).padding(16).card()
                }
                .buttonStyle(.plain)
            }
            if busy { ProgressView() }
            if !message.isEmpty { Text(message).foregroundStyle(Theme.warn) }
            ForEach(departures.indices, id: \.self) { i in
                let train = departures[i]
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(TrainClient.clock(train.time)).font(.serif(.title2)).strikethrough(train.cancelled)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(train.destination).font(.headline)
                        Text([train.line.isEmpty ? nil : "Ligne \(train.line)", train.platform.map { "voie \($0)" },
                              train.cancelled ? "supprimé" : nil].compactMap { $0 }.joined(separator: " · "))
                            .font(.footnote).foregroundStyle(train.cancelled ? Theme.warn : Theme.soft)
                    }
                    Spacer()
                }
                .padding(16)
                .card()
                .accessibilityElement(children: .combine)
            }
            if trains.hasKey {
                Button("Retirer la clé PRIM", role: .destructive) { trains.setKey("") }
                    .padding(.top, 14)
            }
        }
    }

    private func search() {
        run {
            stations = try await trains.stations(named: query)
            if stations.isEmpty { message = "Aucune gare trouvée." }
        }
    }

    private func load() {
        guard let home = trains.home else { return }
        run {
            departures = try await trains.departures(from: home)
            if departures.isEmpty { message = "Aucun train annoncé pour le moment." }
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        busy = true
        message = ""
        Task { @MainActor in
            do { try await work() }
            catch { message = error.localizedDescription }
            busy = false
        }
    }
}

// MARK: - Background tasks

struct TasksView: View {
    @ObservedObject var session: SessionViewModel
    @State private var typed = ""
    @State private var message = ""
    @State private var busy = false

    var body: some View {
        Screen(title: "Tâches de fond") {
            Hint("Dis « Argos, en tâche de fond, … ». Ton serveur lance une session Claude Code dans le cloud ; tu lis le résultat sur claude.ai. Il faut l'avoir réglé une fois sur le serveur (vps/routine.sh).")
            TextField("Une tâche à faire plus tard", text: $typed, axis: .vertical)
                .lineLimit(1...5)
                .padding(16)
                .card()
            if !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                PrimaryButton(title: "Lancer") {
                    busy = true
                    Task {
                        message = await session.startTask(typed.trimmingCharacters(in: .whitespacesAndNewlines))
                        if message.hasPrefix("C'est lancé") { typed = "" }
                        busy = false
                    }
                }
                .disabled(busy)
            }
            if busy { ProgressView() }
            if !message.isEmpty { Text(message) }
            ForEach(session.tasks) { task in
                VStack(alignment: .leading, spacing: 4) {
                    Text(task.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(Theme.soft)
                    Text(task.text)
                    if let url = URL(string: task.url), url.scheme == "https" {
                        Link("Voir la session", destination: url).font(.footnote)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .card()
            }
        }
    }
}
