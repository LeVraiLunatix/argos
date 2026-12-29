import Foundation

/// Sona (trysona.fr): Argos signs in like a TV does (the code is approved from an app already
/// signed in), then drives a device through Sona Connect. It plays nothing itself.
@MainActor final class SonaClient: ObservableObject {
    @Published private(set) var signedIn: Bool
    /// The code to approve while signing in.
    @Published private(set) var userCode: String?

    private static let tokenService = "argos.sona"
    private var token: String { Keychain.load(Self.tokenService) }

    /// Given by the Argos server, so no address is written in the public code.
    var baseURL: URL? {
        get { UserDefaults.standard.string(forKey: "sonaURL").flatMap(URL.init(string:)) }
        set { UserDefaults.standard.set(newValue?.absoluteString, forKey: "sonaURL") }
    }

    /// How Sona names this controller in its list of devices.
    private let deviceID: String = {
        if let saved = UserDefaults.standard.string(forKey: "sonaDevice") { return saved }
        let made = "argos-\(UUID().uuidString.lowercased())"
        UserDefaults.standard.set(made, forKey: "sonaDevice")
        return made
    }()

    init() { signedIn = !Keychain.load(Self.tokenService).isEmpty }

    enum Failure: LocalizedError {
        case notSignedIn, noServer, unreachable, expired, noDevice, refused(Int)

        var errorDescription: String? {
            switch self {
            case .notSignedIn: return "Connecte d'abord Sona dans Modules, Sona."
            case .noServer: return "Je ne connais pas encore l'adresse de Sona : connecte-toi une fois à ton serveur Argos."
            case .unreachable: return "Sona est injoignable."
            case .expired: return "Le code a expiré ou a été refusé."
            case .noDevice: return "Aucun appareil Sona n'est allumé. Ouvre Sona d'abord."
            case .refused(let code): return "Sona a refusé la demande, erreur \(code)."
            }
        }
    }

    private func call(_ path: String, body: [String: Any]? = nil, query: [URLQueryItem] = [], auth: Bool = true) async throws -> [String: Any] {
        guard let baseURL else { throw Failure.noServer }
        var url = baseURL.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        if auth {
            let token = token
            guard !token.isEmpty else { throw Failure.notSignedIn }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) }
        catch { throw Failure.unreachable }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 && auth {
            signOut() // the session was closed on Sona's side
            throw Failure.notSignedIn
        }
        guard (200..<300).contains(code) else { throw Failure.refused(code) }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    // MARK: - Sign in

    /// `open` shows the approval page; this then waits for the approval.
    func signIn(open: (URL) -> Void) async throws {
        let started = try await call("auth/device/start", body: ["name": "Argos"], auth: false)
        guard let deviceCode = started["device_code"] as? String,
              let code = started["user_code"] as? String,
              let link = (started["verify_url"] as? String).flatMap(URL.init(string:)) else { throw Failure.unreachable }
        userCode = code
        defer { userCode = nil }
        open(link)
        let interval = max(2, started["interval"] as? Int ?? 3)
        let deadline = Date().addingTimeInterval(TimeInterval(started["expires_in"] as? Int ?? 600))
        while Date() < deadline {
            try await Task.sleep(for: .seconds(interval))
            do {
                let answer = try await call("auth/device/poll", body: ["device_code": deviceCode], auth: false)
                if let session = answer["session_token"] as? String {
                    signedIn = Keychain.save(session, Self.tokenService)
                    return
                }
            } catch Failure.refused(410) {
                throw Failure.expired
            } catch Failure.unreachable {
                continue // the app was in the background while the code was being approved
            }
        }
        throw Failure.expired
    }

    func signOut() {
        Keychain.save("", Self.tokenService)
        signedIn = false
    }

    // MARK: - Remote control

    struct Player {
        var id: String
        var name: String
        var track: [String: Any]?
        var playing: Bool
        var liked: Bool?
    }

    /// The device that is playing, else one that is switched on (the iPhone first).
    private func player() async throws -> Player {
        let state = try await call("connect/sync", body: ["device_id": deviceID, "name": "Argos", "kind": "iphone"])
        let others = (state["devices"] as? [[String: Any]] ?? []).filter {
            $0["is_me"] as? Bool != true && $0["name"] as? String != "Argos" && $0["online"] as? Bool != false
        }
        let active = state["active_device_id"] as? String
        guard let found = others.first(where: { $0["id"] as? String == active })
                ?? others.first(where: { $0["playing"] as? Bool == true })
                ?? others.first(where: { $0["kind"] as? String == "iphone" })
                ?? others.first,
              let id = found["id"] as? String else { throw Failure.noDevice }
        return Player(id: id, name: found["name"] as? String ?? "", track: found["track"] as? [String: Any],
                      playing: found["playing"] as? Bool ?? false, liked: found["liked"] as? Bool)
    }

    private func command(_ action: String, on player: Player, extra: [String: Any] = [:]) async throws {
        var body: [String: Any] = ["device_id": deviceID, "target": player.id, "action": action]
        body.merge(extra) { _, new in new }
        _ = try await call("connect/command", body: body)
    }

    private static func describe(_ track: [String: Any]) -> String {
        "\(track["title"] as? String ?? "un titre") de \(track["artist"] as? String ?? "un artiste inconnu")"
    }

    /// Does what was asked and says what happened, in one spoken sentence.
    func perform(_ intent: Intent) async -> String {
        do {
            switch intent {
            case .play(let query):
                let target = try await player()
                let found = try await call("search", query: [URLQueryItem(name: "q", value: query), URLQueryItem(name: "limit", value: "20")])
                // The server omits nothing, but a queue must not carry nulls it may refuse.
                let tracks = (found["tracks"] as? [[String: Any]] ?? []).map { $0.filter { !($0.value is NSNull) } }
                guard let first = tracks.first else { return "Je n'ai rien trouvé pour \(query) sur Sona." }
                try await command("play_tracks", on: target, extra: ["queue": tracks, "index": 0, "name": "Argos : \(query)"])
                return "Je lance \(Self.describe(first))."
            case .pause:
                try await command("pause", on: player())
                return "Pause."
            case .resume:
                try await command("play", on: player())
                return "Je reprends."
            case .next:
                try await command("next", on: player())
                return "Titre suivant."
            case .previous:
                try await command("previous", on: player())
                return "Titre précédent."
            case .like:
                let target = try await player()
                guard let track = target.track else { return "Rien ne joue en ce moment." }
                // The command toggles: never remove a like by asking for it again.
                if target.liked == true { return "Tu l'aimes déjà." }
                try await command("like", on: target)
                return "J'ajoute \(Self.describe(track)) à tes titres aimés."
            case .nowPlaying:
                let target = try await player()
                guard let track = target.track else { return "Rien ne joue en ce moment." }
                return "C'est \(Self.describe(track))\(target.playing ? "" : ", en pause")."
            default:
                return "Je ne sais pas faire ça avec Sona."
            }
        } catch {
            return error.localizedDescription
        }
    }
}
