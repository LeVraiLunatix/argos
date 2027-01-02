import SwiftUI
import Charts
import UserNotifications

/// What Argos may spend on the paid model, what it has spent, and the ways to stop it.
/// Every figure is the server's record of real requests.
struct IntelligenceView: View {
    @ObservedObject var session: SessionViewModel
    @State private var key = ""
    @State private var question = ""

    private static let profiles = [("offline", "Hors ligne"), ("economy", "Éco"), ("balanced", "Équilibré"), ("performance", "Perf.")]
    private static let profileHints = [
        "offline": "Rien ne part chez Claude. L'iPhone répond seul quand il le peut.",
        "economy": "L'iPhone d'abord, puis Haiku, avec des réponses courtes et des images réduites.",
        "balanced": "Haiku avec plus de contexte. Sonnet seulement si tu le demandes.",
        "performance": "Plus de contexte et des images plus fines. Le budget s'applique toujours.",
    ]

    var body: some View {
        Screen(title: "Intelligence") {
            if let error = session.usageError { Text(error).font(.subheadline).foregroundStyle(Theme.warn) }
            if let usage = session.usage {
                if usage.configured {
                    spending(usage)
                    emergency(usage)
                    profile
                    sonnet(usage)
                    live(usage)
                    budget(usage)
                    history(usage.stats)
                    details(usage)
                    recent(usage)
                } else {
                    noKey
                    profile
                }
                if usage.configured { options(usage) }
            } else {
                profile
                Button("Réessayer") { Task { await session.refreshUsage() } }.buttonStyle(.glass)
            }
            card("Sur l'iPhone") {
                line("Modèle Apple", OnDevice.modelStatus)
                hint("Gratuit et sans réseau : heure, calculs, batterie, musique, notes, lecture de texte. Dis « mode hors ligne » pour ne rien envoyer.")
            }
        }
        .refreshable { await session.refreshUsage() }
        .task {
            await session.refreshUsage()
            // For the budget warnings. In the simulator the prompt would hide the screenshots.
            #if !targetEnvironment(simulator)
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            #endif
        }
    }

    // MARK: - Cards

    private func spending(_ usage: UsageReport) -> some View {
        let stats = usage.stats
        return card("Ce mois-ci") {
            Text(UsageReport.dollars(stats.spentUSD)).font(.serif(.largeTitle)).contentTransition(.numericText())
                .animation(.default, value: stats.spentUSD)
            ProgressView(value: min(stats.spentUSD, stats.budgetUSD), total: max(stats.budgetUSD, 0.000_001))
                .tint(stats.level >= 75 ? Theme.warn : Theme.blue)
                .accessibilityLabel("Part du budget dépensée")
            line("Budget", UsageReport.dollars(stats.budgetUSD))
            line("Reste", UsageReport.dollars(stats.remainingUSD))
            line("Fin de mois, à ce rythme", UsageReport.dollars(stats.projectedUSD))
            line("Repart à zéro le", stats.period.next)
            if stats.level >= 100 { hint("Budget atteint : plus aucune requête payante jusque-là.") }
            else if stats.level >= 90 { hint("Plus de 90 % : tout passe en mode économie.") }
            if stats.estimatedRequests > 0 {
                hint("\(stats.estimatedRequests) requête(s) coupée(s) en route, comptée(s) au maximum possible.")
            }
            hint("Compte les requêtes d'Argos seulement. La facture de référence est celle de la console Anthropic.")
        }
    }

    private func emergency(_ usage: UsageReport) -> some View {
        let stopped = usage.settings.paidDisabled
        return Button {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            if !stopped { session.stopLiveVision() }
            Task { await session.updateAI(["paidDisabled": !stopped]) }
        } label: {
            Label(stopped ? "Réactiver les requêtes payantes" : "Couper toutes les requêtes payantes",
                  systemImage: stopped ? "play.circle" : "stop.circle.fill")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .tint(stopped ? Theme.blue : Theme.warn)
        .foregroundStyle(Theme.onBlue)
        .controlSize(.large)
    }

    private var profile: some View {
        card("Profil") {
            Picker("Profil", selection: Binding(get: { session.config.aiProfile },
                                                set: { name in Task { await session.setProfile(name) } })) {
                ForEach(Self.profiles, id: \.0) { Text($0.1).tag($0.0) }
            }
            .pickerStyle(.segmented)
            hint(Self.profileHints[session.config.aiProfile] ?? "")
            hint("À la voix : « mode économie », « mode hors ligne »…")
        }
    }

    private func sonnet(_ usage: UsageReport) -> some View {
        card("Sonnet, le modèle puissant") {
            Toggle("Autoriser Sonnet", isOn: setting(usage.settings.sonnetAllowed, "sonnetAllowed"))
            if let most = usage.premiumRequestMaxUSD {
                let prices = usage.pricing?.models ?? []
                if let premium = prices.first(where: { $0.id == usage.settings.premiumModel }),
                   let everyday = prices.first(where: { $0.id == usage.settings.defaultModel }), everyday.inputPerMTok > 0 {
                    hint("\(Int((premium.inputPerMTok / everyday.inputPerMTok).rounded())) fois le prix de \(everyday.label).")
                }
                hint("Une question à \(usage.label(usage.settings.premiumModel)) coûte au plus environ \(UsageReport.dollars(most)).")
            }
            if usage.settings.sonnetAllowed {
                if ["balanced", "performance"].contains(session.config.aiProfile) {
                    TextField("Question pour Sonnet", text: $question, axis: .vertical).lineLimit(1...4)
                    Button("Demander à Sonnet") {
                        let asked = question.trimmingCharacters(in: .whitespacesAndNewlines)
                        question = ""
                        Task { await session.askPremium(asked) }
                    }
                    .buttonStyle(.glass)
                    .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !session.isConnected)
                    hint("Ou dis « avec Sonnet, … ». Il n'est jamais choisi tout seul.")
                } else {
                    hint("Passe en profil Équilibré ou Performance pour t'en servir.")
                }
            }
        }
    }

    private func live(_ usage: UsageReport) -> some View {
        card("Vision en direct") {
            hint("Argos décrit ce que tu vois quand la scène change. La caméra et son voyant restent allumés, cinq minutes au plus.")
            if let frame = usage.liveFrameMaxUSD {
                let perMinute = frame * 60 / max(session.config.liveInterval, 3)
                hint("Au plus environ \(UsageReport.dollars(min(perMinute, usage.settings.liveMaxUSD))) par minute.")
            }
            Stepper("Un regard toutes les \(Int(session.config.liveInterval)) s", value: $session.config.liveInterval, in: 3...30, step: 1)
            amount("Plafond par séance", usage.settings.liveMaxUSD, step: 0.05, range: 0.05...2, key: "liveMaxUSD")
            Button {
                if session.liveVision { session.stopLiveVision() } else { session.startLiveVision() }
            } label: {
                Text(session.liveVision ? "Arrêter la vision en direct" : "Démarrer la vision en direct").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
            .disabled(!session.liveVision && (!session.isConnected || session.config.cameraOff
                      || session.config.aiProfile == "offline" || !usage.usesAPI))
            if let caption = session.liveCaption { Text(caption) }
        }
    }

    private func budget(_ usage: UsageReport) -> some View {
        card("Budget") {
            amount("Par mois", usage.settings.budgetUSD, step: 1, range: 0...100, key: "budgetUSD")
            Stepper("Repart le \(usage.settings.billingDay) du mois", value: Binding(
                get: { usage.settings.billingDay },
                set: { day in Task { await session.updateAI(["billingDay": day]) } }), in: 1...28)
            hint("Argos ne l'augmente jamais et n'achète jamais de crédit. Alertes à 50, 75, 90 et 100 %.")
        }
    }

    @ViewBuilder
    private func history(_ stats: UsageReport.Stats) -> some View {
        if !stats.days.isEmpty {
            card("Jour par jour") {
                Chart(stats.days) { day in
                    BarMark(x: .value("Jour", String(day.date.suffix(2))), y: .value("Dépense en dollars", day.usd))
                        .foregroundStyle(Theme.blue)
                        .accessibilityLabel(day.date)
                        .accessibilityValue("\(UsageReport.dollars(day.usd)), \(day.requests) requêtes")
                }
                .frame(height: 150)
            }
        }
    }

    private func details(_ usage: UsageReport) -> some View {
        let stats = usage.stats
        return card("Détail du mois") {
            line("Requêtes à Claude", "\(stats.requests)")
            line("Réponses de l'iPhone", "\(stats.local)")
            line("Passées par Claude Code", "\(stats.agent)")
            line("Tokens envoyés", "\(stats.tokens.input + stats.tokens.cacheWrite + stats.tokens.cacheRead)")
            line("Tokens reçus", "\(stats.tokens.output)")
            line("Relus dans le cache", "\(stats.tokens.cacheRead)")
            line("Économisé par le cache", UsageReport.dollars(stats.cacheSavedUSD))
            line("Dont images (environ)", UsageReport.dollars(stats.visionUSD))
            line("Appels d'outils", "\(stats.toolCalls)")
            ForEach(stats.models) { line(usage.label($0.model), "\($0.requests) · \(UsageReport.dollars($0.usd))") }
            ForEach(stats.kinds) { kind in
                line(["chat": "Conversation", "vision": "Vision", "live": "Vision en direct", "summary": "Résumés"][kind.kind] ?? kind.kind,
                     "\(kind.requests) · \(UsageReport.dollars(kind.usd))")
            }
        }
    }

    @ViewBuilder
    private func recent(_ usage: UsageReport) -> some View {
        if !usage.stats.recent.isEmpty {
            card("Dernières requêtes") {
                ForEach(Array(usage.stats.recent.prefix(8).enumerated()), id: \.offset) { _, request in
                    let time = Date(timeIntervalSince1970: request.at / 1000).formatted(date: .abbreviated, time: .shortened)
                    let note = request.status == "estimated" ? " · estimé" : request.status == "failed" ? " · refusée" : ""
                    line("\(time) · \(usage.label(request.model))\(note)", UsageReport.dollars(request.usd))
                }
            }
        }
    }

    private var noKey: some View {
        card("Pas de clé API") {
            hint("Tes questions passent par la session Claude Code du serveur, avec ton abonnement : rien à payer en plus.")
            hint("Pour des réponses directes, plus rapides, sous budget : crée une clé sur platform.claude.com et achètes-y du crédit. Un abonnement Claude Pro ne comprend pas l'API.")
            keyField
        }
    }

    private var keyField: some View {
        VStack(alignment: .leading, spacing: 8) {
            SecureField("Clé API (sk-ant-…)", text: $key)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Envoyer au serveur") {
                let typed = key.trimmingCharacters(in: .whitespacesAndNewlines)
                Task { if await session.saveAPIKey(typed) { key = "" } }
            }
            .buttonStyle(.glass)
            .disabled(key.isEmpty || !session.isConnected)
            hint("La clé reste sur ton serveur. L'iPhone ne la garde pas et ne peut pas la relire.")
        }
    }

    private func options(_ usage: UsageReport) -> some View {
        card("Réglages de l'API") {
            Picker("Qui répond", selection: setting(usage.settings.engine, "engine")) {
                Text("API, sous budget").tag("api")
                Text("Claude Code").tag("claude-code")
            }
            .pickerStyle(.segmented)
            hint("Avec Claude Code, tout passe par la session du serveur et ton abonnement. « Claude Code, … » y envoie une seule demande.")
            Toggle("Voix du serveur (ElevenLabs, payante)", isOn: setting(usage.settings.serverVoice, "serverVoice"))
            hint("La voix du serveur est facturée par ElevenLabs et n'entre pas dans ce budget.")
            DisclosureGroup("Clé API") {
                keyField
                Button("Retirer la clé du serveur", role: .destructive) { Task { _ = await session.saveAPIKey("") } }
            }
            if let pricing = usage.pricing {
                ForEach(pricing.models) { model in
                    line("\(model.label), par million de tokens",
                         "\(UsageReport.dollars(model.inputPerMTok)) / \(UsageReport.dollars(model.outputPerMTok))")
                }
                hint("Tarifs relevés le \(pricing.version).")
                if let source = URL(string: pricing.source) { Link("Vérifier les tarifs", destination: source).font(.footnote) }
            } else {
                hint("La table des tarifs du serveur est illisible : les requêtes payantes sont bloquées.")
            }
        }
    }

    // MARK: - Building blocks

    private func card(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.serif(.title2)).accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .card()
    }

    private func line(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).font(.subheadline).foregroundStyle(Theme.soft)
            Spacer()
            Text(value).font(.subheadline.weight(.semibold)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
    }

    private func setting<Value>(_ value: Value, _ key: String) -> Binding<Value> {
        Binding(get: { value }, set: { new in Task { await session.updateAI([key: new]) } })
    }

    private func amount(_ name: String, _ value: Double, step: Double, range: ClosedRange<Double>, key: String) -> some View {
        Stepper("\(name) : \(UsageReport.dollars(value))", value: Binding(
            get: { value },
            set: { new in Task { await session.updateAI([key: (new * 100).rounded() / 100]) } }), in: range, step: step)
    }
}

/// Shown over every screen while Argos is looking.
struct LiveVisionBanner: View {
    @ObservedObject var session: SessionViewModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "eye.fill").symbolEffect(.pulse)
            Text("Vision en direct").font(.subheadline.weight(.semibold))
            Spacer()
            Button("Arrêter") { session.stopLiveVision() }.buttonStyle(.glass)
        }
        .foregroundStyle(Theme.warn)
        .padding(12)
        .card(18)
        .padding(.horizontal, 16)
    }
}
