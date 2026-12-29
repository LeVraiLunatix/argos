import Foundation

struct Station: Codable, Equatable, Identifiable {
    var id: String     // zone d'arrêt ("zdaid") of the open data, PRIM's StopArea number
    var name: String
    var town: String
}

/// Next trains in Île-de-France: station names from the open data (no key), times from PRIM
/// (the owner's own free key, kept in the Keychain).
@MainActor final class TrainClient: ObservableObject {
    @Published private(set) var hasKey: Bool
    @Published var home: Station? {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(home), forKey: "homeStation") }
    }
    private var lineNames: [String: String] = [:]
    private static let keyService = "argos.prim"
    private static let openData = "https://data.iledefrance-mobilites.fr/api/explore/v2.1/catalog/datasets"

    init() {
        hasKey = !Keychain.load(Self.keyService).isEmpty
        home = UserDefaults.standard.data(forKey: "homeStation").flatMap { try? JSONDecoder().decode(Station.self, from: $0) }
    }

    func setKey(_ key: String) {
        hasKey = Keychain.save(key, Self.keyService) && !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    enum Failure: LocalizedError {
        case noKey, unreachable, badKey, quota, unknownStation(String), refused(Int)

        var errorDescription: String? {
            switch self {
            case .noKey: return "Il manque ta clé PRIM, à ajouter dans Modules, Transports."
            case .unreachable: return "Les horaires sont injoignables."
            case .badKey: return "PRIM refuse ta clé."
            case .quota: return "Le quota PRIM du jour est atteint."
            case .unknownStation(let name): return "Je ne connais pas de gare nommée \(name) en Île-de-France."
            case .refused(let code): return "PRIM a répondu par une erreur \(code)."
            }
        }
    }

    private func get(_ url: URL, key: String? = nil) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        if let key { request.setValue(key, forHTTPHeaderField: "apikey") }
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) }
        catch { throw Failure.unreachable }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return data
        case 401, 403: throw Failure.badKey
        case 429: throw Failure.quota
        case let code: throw Failure.refused(code)
        }
    }

    private func records(_ dataset: String, where clause: String) async throws -> [[String: Any]] {
        var components = URLComponents(string: "\(Self.openData)/\(dataset)/records")!
        components.queryItems = [URLQueryItem(name: "where", value: clause), URLQueryItem(name: "limit", value: "20")]
        let data = try await get(components.url!)
        let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return body?["results"] as? [[String: Any]] ?? []
    }

    /// Railway stations whose name matches, exact name first.
    func stations(named query: String) async throws -> [Station] {
        // The name goes inside a quoted string of the query language.
        let safe = query.filter { $0 != "\"" && $0 != "\\" }.trimmingCharacters(in: .whitespaces)
        guard !safe.isEmpty else { return [] }
        let found = try await records("zones-d-arrets", where: "search(zdaname, \"\(safe)\") and zdatype=\"railStation\"")
        func key(_ name: String) -> String {
            name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).replacingOccurrences(of: "-", with: " ")
        }
        return found.compactMap { record in
            guard let id = record["zdaid"] as? String, let name = record["zdaname"] as? String else { return nil }
            return Station(id: id, name: name, town: record["zdatown"] as? String ?? "")
        }
        .sorted { (key($0.name) == key(safe) ? 0 : 1, $0.name.count) < (key($1.name) == key(safe) ? 0 : 1, $1.name.count) }
    }

    func departures(from station: Station) async throws -> [Departure] {
        let key = Keychain.load(Self.keyService)
        guard !key.isEmpty else { throw Failure.noKey }
        var components = URLComponents(string: "https://prim.iledefrance-mobilites.fr/marketplace/stop-monitoring")!
        components.queryItems = [URLQueryItem(name: "MonitoringRef", value: "STIF:StopArea:SP:\(station.id):")]
        let data = try await get(components.url!, key: key)
        guard let all = Departure.parse(data) else { throw Failure.refused(200) }
        let soon = Date().addingTimeInterval(-30)
        var coming = all.filter { $0.time >= soon && $0.destination != station.name }.prefix(12).map { $0 }
        for i in coming.indices { coming[i].line = await lineName(coming[i].line) }
        return coming
    }

    private func lineName(_ id: String) async -> String {
        guard !id.isEmpty, id.allSatisfy({ $0.isLetter || $0.isNumber }) else { return "" }
        if let known = lineNames[id] { return known }
        let found = try? await records("referentiel-des-lignes", where: "id_line=\"\(id)\"")
        guard let name = found?.first?["shortname_line"] as? String else { return "" }
        lineNames[id] = name
        return name
    }

    static func clock(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute().locale(Locale(identifier: "fr_FR")))
    }

    /// The spoken answer: the two next trains, towards `toward` when a direction was named.
    func answer(from: String?, toward: String?) async -> String {
        do {
            guard hasKey else { throw Failure.noKey }
            let station: Station
            if let from {
                guard let found = try await stations(named: from).first else { throw Failure.unknownStation(from) }
                station = found
            } else if let home {
                station = home
            } else {
                return "De quelle gare ? Dis « prochain train à Meaux », ou choisis ta gare dans Modules, Transports."
            }
            var coming = try await departures(from: station)
            if let toward {
                coming = coming.filter { $0.destination.range(of: toward, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
                if coming.isEmpty { return "Je ne vois pas de train annoncé vers \(toward) depuis \(station.name)." }
            }
            guard !coming.isEmpty else { return "Aucun train annoncé à \(station.name) pour le moment." }
            let said = coming.prefix(2).map { train in
                "\(Self.clock(train.time)) pour \(train.destination)"
                    + (train.platform.map { ", voie \($0)" } ?? "")
                    + (train.cancelled ? ", supprimé" : "")
            }
            return "À \(station.name) : \(said.joined(separator: ", puis "))."
        } catch {
            return error.localizedDescription
        }
    }
}
