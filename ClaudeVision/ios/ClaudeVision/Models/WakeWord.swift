import Foundation

/// The words that call the assistant: "Dis Argos", "Hey Claude", "Oye Claude".
enum WakeWord {
    /// Phrases the speech recognizer should expect.
    static func hints(_ word: String, language: String) -> [String] {
        let greetings = ["fr": ["Dis"], "es": ["Oye", "Hola"]][language] ?? ["Hey"]
        return greetings.map { "\($0) \(word)" } + [word]
    }

    /// "Dis Argos, c'est quoi ça" -> "C'est quoi ça"; "Dis Argos" -> "";
    /// no wake word at the start -> nil. Accepts common mishearings of some names.
    static func strip(_ text: String, word: String) -> String? {
        let w = word.lowercased().trimmingCharacters(in: .whitespaces)
        guard !w.isEmpty else { return nil }
        var variants = [String]()
        // Longest first, so "Mark's" isn't cut short at "Mark".
        if w == "mars" { variants += ["mars's", "mark's", "mar's", "mars'", "marks", "mark"] }
        // Spanish recognition tends to hear "Claude" as "Clod", "Clot", "Cloud" or "Claud".
        if w == "claude" { variants += ["claude's", "cloud's", "clouds", "cloud", "claud", "clod", "clot", "clode", "clau"] }
        if w == "argos" { variants += ["argots", "argot", "argo", "arcos"] }
        variants.append(NSRegularExpression.escapedPattern(for: w))
        // Greetings in French, English and Spanish: "Dis Argos", "Hey Claude", "Oye Claude".
        let greetings = "dis|dit|salut|hey|hi|hay|okay|ok|yo|oye|óyeme|oyes|hola|ey|ei|oiga"
        let pattern = "^\\W*(?:(?:" + greetings + ")[\\s,]+)?(?:" + variants.joined(separator: "|") + ")\\b[\\s,.!?¡:;-]*"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        var rest = ns.substring(from: m.range.upperBound).trimmingCharacters(in: .whitespacesAndNewlines)
        // Capitalize the first letter, after a Spanish "¿" if there is one.
        let lead = rest.hasPrefix("¿") ? "¿" : ""
        var body = rest.dropFirst(lead.count)
        if let first = body.first { body = Substring(first.uppercased()) + body.dropFirst() }
        rest = lead + body
        return rest
    }
}
