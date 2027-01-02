import AppIntents
import Combine

/// What Siri asks the app to show.
@MainActor final class AppRouter: ObservableObject {
    static let shared = AppRouter()
    @Published var ask = false
}

struct AskArgosIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Argos"
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        AppRouter.shared.ask = true
        return .result()
    }
}

/// Written on the iPhone like a dictated note; it reaches the server the next time Argos connects.
struct KeepNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Keep a note"

    @Parameter(title: "Note", requestValueDialog: "What should I note?")
    var text: String

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { throw $text.needsValueError() }
        do {
            try CaptureStore.shared.add(.note, text: note, photo: nil)
        } catch {
            return .result(dialog: "I couldn't save it on the iPhone.")
        }
        return .result(dialog: "Noted.")
    }
}

/// The two next trains from the station chosen in Modules, without opening the app.
struct NextTrainIntent: AppIntent {
    static let title: LocalizedStringResource = "Next train"

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let answer = await TrainClient().answer(from: nil, toward: nil)
        return .result(dialog: "\(answer)")
    }
}

/// The phrases Siri knows without any setup. Their translations are in AppShortcuts.xcstrings.
struct ArgosShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskArgosIntent(), phrases: ["Ask \(.applicationName)"],
                    shortTitle: "Ask Argos", systemImageName: "eye")
        AppShortcut(intent: KeepNoteIntent(), phrases: ["Take a note with \(.applicationName)"],
                    shortTitle: "Keep a note", systemImageName: "pencil")
        AppShortcut(intent: NextTrainIntent(), phrases: ["Next train with \(.applicationName)"],
                    shortTitle: "Next train", systemImageName: "tram")
    }
}
