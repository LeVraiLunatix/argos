import Foundation

/// What the server says about the API: its settings and what was really used.
/// See GET /ai/usage in channel/server.ts.
struct UsageReport: Decodable {
    struct Settings: Decodable {
        var engine: String
        var budgetUSD: Double
        var billingDay: Int
        var profile: String
        var sonnetAllowed: Bool
        var paidDisabled: Bool
        var serverVoice: Bool
        var defaultModel: String
        var premiumModel: String
        var liveMaxUSD: Double
        var liveMaxFrames: Int
    }
    struct Price: Decodable, Identifiable {
        var id, label: String
        var premium: Bool
        var inputPerMTok, outputPerMTok: Double
    }
    struct Pricing: Decodable { var version, source: String; var models: [Price] }
    struct Period: Decodable { var key, next: String; var day, days: Int }
    struct Tokens: Decodable { var input, output, cacheWrite, cacheRead, image: Int }
    struct Day: Decodable, Identifiable { var date: String; var usd: Double; var requests: Int; var id: String { date } }
    struct Model: Decodable, Identifiable { var model: String; var requests: Int; var usd: Double; var id: String { model } }
    struct Kind: Decodable, Identifiable { var kind: String; var requests: Int; var usd: Double; var id: String { kind } }
    struct Request: Decodable {
        var at: Double
        var model, kind, status: String
        var usd: Double
        var input, output, ms: Int
    }
    struct Stats: Decodable {
        var period: Period
        var budgetUSD, spentUSD, remainingUSD, projectedUSD: Double
        var level, requests, estimatedRequests: Int
        var tokens: Tokens
        var visionUSD, cacheSavedUSD: Double
        var toolCalls, local, agent: Int
        var days: [Day]
        var models: [Model]
        var kinds: [Kind]
        var recent: [Request]
    }

    var configured: Bool
    var settings: Settings
    var pricing: Pricing?
    var premiumRequestMaxUSD, liveFrameMaxUSD: Double?
    var stats: Stats

    /// Questions go straight to the API (otherwise to the Claude Code session).
    var usesAPI: Bool { configured && settings.engine == "api" }

    func label(_ model: String) -> String { pricing?.models.first { $0.id == model }?.label ?? model }

    /// "0,0012 $": small sums keep enough digits to mean something.
    static func dollars(_ usd: Double) -> String {
        let digits = usd == 0 || usd >= 0.1 ? 2 : usd >= 0.01 ? 3 : 4
        return usd.formatted(.number.precision(.fractionLength(digits)).locale(Locale(identifier: "fr_FR"))) + " $"
    }
}
