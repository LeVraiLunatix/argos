import SwiftUI
import MWDATCore

struct HomeView: View {
    @ObservedObject var session: SessionViewModel
    @ObservedObject var glasses: RayBanManager
    let onAsk: () -> Void
    let onOpen: (Module) -> Void
    @State private var settled = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 9) {
                    ArgosEye(size: 26).accessibilityHidden(true)
                    Text("Argos").font(.serif(.title)).accessibilityAddTraits(.isHeader)
                }
                .frame(height: 44)

                status
                    .opacity(settled ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.7), value: settled)

                setup

                Text("Que veux-tu voir ?")
                    .font(.serif(.largeTitle))
                    .padding(.top, 14)
                    .accessibilityAddTraits(.isHeader)
                shortcuts
            }
            .padding(.horizontal, 22)
            .overlay(alignment: .top) {
                GlassesBanner(settled: $settled).id(session.modelStamp).padding(.horizontal, 8).frame(height: 300)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .background(PaperBackground())
        .foregroundStyle(Theme.ink)
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Batterie des lunettes").font(.footnote).foregroundStyle(Theme.soft).padding(.top, 20)
            Text(glasses.batteryLevel.map { "\($0) %" } ?? "Inconnue")
                .font(.custom("InstrumentSerif-Regular", size: glasses.batteryLevel == nil ? 56 : 108, relativeTo: .largeTitle))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .accessibilityLabel(glasses.batteryLevel.map { "\($0) pour cent" } ?? "Inconnue")
                .padding(.vertical, glasses.batteryLevel == nil ? 8 : 0)
            Text(chargeText).font(.subheadline).foregroundStyle(Theme.soft)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                stat("Portées", donText)
                stat("Branches", hingeText)
                stat("Température", thermalText)
                stat("Serveur", session.isConnected ? "En ligne" : "Injoignable",
                     color: session.isConnected ? Theme.blue : Theme.warn)
            }
            .padding(.top, 18)
        }
    }

    private func stat(_ label: String, _ value: String, color: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(Theme.soft)
            Text(value).font(.headline).foregroundStyle(color ?? (value == "Inconnu" ? Theme.soft : Theme.ink))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .card(20)
        .accessibilityElement(children: .combine)
    }

    private var chargeText: String {
        guard glasses.batteryLevel != nil else { return "Lunettes non connectées" }
        return glasses.isCharging ? "En charge" : "Pas en charge"
    }

    private var donText: String {
        switch glasses.donState {
        case .donned: return "Oui"
        case .doffed: return "Non"
        default: return "Inconnu"
        }
    }

    private var hingeText: String {
        switch glasses.hingeState {
        case .open: return "Ouvertes"
        case .closed: return "Fermées"
        default: return "Inconnu"
        }
    }

    private var thermalText: String {
        switch glasses.thermalLevel {
        case .unknown: return "Inconnu"
        case ThermalLevel.none, .light: return "Normale"
        case .moderate: return "Tiède"
        default: return "Élevée"
        }
    }

    /// Only what is still missing to get going.
    @ViewBuilder
    private var setup: some View {
        if !session.config.anyHostIsUsable {
            VStack(alignment: .leading, spacing: 6) {
                Text("Relie ton serveur").font(.serif(.title3))
                Text("Scanne avec l'appareil photo le QR affiché par le serveur.")
                    .font(.subheadline).foregroundStyle(Theme.soft)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .card()
        } else if let error = session.errorMessage {
            Text(error)
                .font(.subheadline)
                .foregroundStyle(Theme.warn)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .card()
        }
        if !glasses.isRegistered {
            Button("Autoriser les lunettes dans Meta AI") {
                Task { await session.connectGlasses() }
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.blue)
            .foregroundStyle(Theme.onBlue)
            .frame(maxWidth: .infinity)
        }
    }

    private var shortcuts: some View {
        GlassEffectContainer {
            HStack(alignment: .top) {
                shortcut("Demander", "eye", prominent: true, action: onAsk)
                shortcut("Noter", "pencil") { onOpen(.capture) }
                shortcut("Musique", "music.note") { onOpen(.sona) }
                shortcut("Trains", "tram") { onOpen(.trains) }
            }
        }
    }

    private func shortcut(_ title: String, _ icon: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(prominent ? Theme.onBlue : Theme.blue)
                    .frame(width: 62, height: 62)
                    .glassEffect(prominent ? .regular.tint(Theme.blue).interactive() : .regular.interactive(), in: .circle)
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }
}
