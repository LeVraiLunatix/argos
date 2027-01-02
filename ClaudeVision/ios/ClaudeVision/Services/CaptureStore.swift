import Foundation

struct Capture: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case note, idea, photo }
    var id = UUID()
    var kind: Kind
    var text: String
    var date = Date()
    var photoFile: String?
    var sent = false

    var title: String { kind == .idea ? "Idée" : kind == .photo ? "Photo" : "Note" }
}

/// Notes, ideas and photos: written on the iPhone first, sent to the server when it answers.
@MainActor final class CaptureStore: ObservableObject {
    /// The app and Siri write through the same one, so neither overwrites the other's notes.
    static let shared = CaptureStore()
    @Published private(set) var items: [Capture] = []
    private let folder: URL
    private var index: URL { folder.appendingPathComponent("captures.json") }
    private var sending = false

    init(folder: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Captures")) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: index) {
            do {
                items = try JSONDecoder().decode([Capture].self, from: data)
            } catch {
                // Keep the unreadable file: the next save must not replace it.
                try? FileManager.default.moveItem(at: index, to: folder.appendingPathComponent("captures-\(Int(Date().timeIntervalSince1970)).json"))
            }
        }
    }

    /// Throws when the iPhone could not keep it, so nothing is ever said to be noted when it is not.
    func add(_ kind: Capture.Kind, text: String, photo: Data?) throws {
        var capture = Capture(kind: kind, text: text)
        if let photo {
            let name = "\(capture.id.uuidString.lowercased()).jpg"
            try photo.write(to: folder.appendingPathComponent(name), options: .atomic)
            capture.photoFile = name
        }
        try write(items + [capture])
    }

    func delete(_ capture: Capture) {
        if let url = photoURL(capture) { try? FileManager.default.removeItem(at: url) }
        try? write(items.filter { $0.id != capture.id })
    }

    func photoURL(_ capture: Capture) -> URL? {
        capture.photoFile.map { folder.appendingPathComponent($0) }
    }

    /// Sends what the server does not have yet, oldest first; stops at the first failure.
    func send(to server: ArgosServer) async {
        guard !sending else { return }
        sending = true
        defer { sending = false }
        while let capture = items.first(where: { !$0.sent }) {
            do {
                try await server.upload(capture, photo: photoURL(capture).flatMap { try? Data(contentsOf: $0) })
                var updated = items
                guard let i = updated.firstIndex(where: { $0.id == capture.id }) else { continue }
                updated[i].sent = true
                try write(updated)
            } catch {
                return
            }
        }
    }

    private func write(_ updated: [Capture]) throws {
        try JSONEncoder().encode(updated).write(to: index, options: .atomic)
        items = updated
    }
}
