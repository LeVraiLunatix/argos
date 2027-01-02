import Foundation
import UIKit

struct HealthResponse: Decodable {
    let status: String
}

struct TranscriptMessage: Identifiable {
    let id = UUID()
    let role: Role
    let text: String
    let timestamp: Date
    /// The picture sent with this request, shown as a thumbnail.
    var photo: UIImage?

    enum Role {
        case user
        case assistant
    }

    init(role: Role, text: String) {
        self.role = role
        self.text = text
        self.timestamp = Date()
    }
}
