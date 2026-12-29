import Foundation

/// One train, as PRIM (Île-de-France Mobilités, SIRI StopMonitoring) gives it.
struct Departure: Equatable {
    var line: String        // "C01730", named later from the open data
    var destination: String
    var time: Date
    var platform: String?
    var cancelled: Bool

    static func parse(_ data: Data) -> [Departure]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let siri = root["Siri"] as? [String: Any],
              let service = siri["ServiceDelivery"] as? [String: Any],
              let deliveries = service["StopMonitoringDelivery"] as? [[String: Any]] else { return nil }
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        func text(_ any: Any?) -> String? {
            if let list = any as? [[String: Any]] { return list.first?["value"] as? String }
            return (any as? [String: Any])?["value"] as? String
        }
        let visits = deliveries.first?["MonitoredStopVisit"] as? [[String: Any]] ?? []
        return visits.compactMap { visit in
            guard let journey = visit["MonitoredVehicleJourney"] as? [String: Any],
                  let call = journey["MonitoredCall"] as? [String: Any],
                  // No departure time: the train ends here.
                  let raw = (call["ExpectedDepartureTime"] ?? call["AimedDepartureTime"]) as? String,
                  let time = precise.date(from: raw) ?? plain.date(from: raw) else { return nil }
            let line = text(journey["LineRef"])?.split(separator: ":").last.map(String.init) ?? ""
            return Departure(line: line,
                             destination: text(journey["DestinationName"]) ?? "destination inconnue",
                             time: time,
                             platform: text(call["DeparturePlatformName"]) ?? text(call["ArrivalPlatformName"]),
                             cancelled: (call["DepartureStatus"] as? String)?.lowercased() == "cancelled")
        }
        .sorted { $0.time < $1.time }
    }
}
