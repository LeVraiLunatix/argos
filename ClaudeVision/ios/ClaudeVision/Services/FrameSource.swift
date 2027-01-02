import Foundation
import Combine

enum FrameSourceStatus {
    case disconnected
    case connecting
    case connected
    case error(String)

    var label: String {
        switch self {
        case .disconnected: return String(localized: "Disconnected")
        case .connecting: return String(localized: "Connecting...")
        case .connected: return String(localized: "Connected")
        case .error(let msg): return String(localized: "Error: \(msg)")
        }
    }

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}
