import Foundation

/// What the phone handles itself, without Claude, so it keeps working when the server is away.
/// Anything else returns nil and goes to Claude. French only, like the app.
enum Intent: Equatable {
    case note(String)   // empty: ask what to write
    case idea(String)
    case photo(String)
    case play(String)
    case pause, resume, next, previous, like, nowPlaying
    case trains(from: String?, toward: String?)
    case task(String)   // empty: ask what to do

    static func parse(_ text: String) -> Intent? {
        let original = text.replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        // Same length as `original`, so a position in one is a position in the other.
        let plain = original.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))

        func whole(_ pattern: String) -> Bool {
            plain.range(of: "^(?:\(pattern))$", options: .regularExpression) != nil
        }
        /// What follows `pattern` when the sentence starts with it, as it was said.
        func after(_ pattern: String) -> String? {
            guard let found = plain.range(of: "^(?:\(pattern))(?![a-z0-9'])", options: .regularExpression) else { return nil }
            let length = plain.distance(from: plain.startIndex, to: found.upperBound)
            return String(original.dropFirst(length))
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ",:;.-")))
        }
        /// The first capture group of `pattern` found anywhere, as it was said.
        func group(_ pattern: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: plain, range: NSRange(plain.startIndex..., in: plain)),
                  let found = Range(match.range(at: 1), in: plain) else { return nil }
            let start = plain.distance(from: plain.startIndex, to: found.lowerBound)
            let length = plain.distance(from: found.lowerBound, to: found.upperBound)
            return String(original.dropFirst(start).prefix(length))
        }

        let song = "(?:chanson|titre|morceau|musique|son)"
        if whole("pause|(?:mets? )?(?:la musique )?en pause|(?:arrete|coupe|stoppe?|pause) (?:la )?\(song)|mets (?:la )?musique en pause") { return .pause }
        if whole("(?:reprends|relance|remets|lance|mets) (?:la )?(?:musique|lecture)") { return .resume }
        if whole("suivante?|\(song) suivante?|passe (?:a )?(?:la |le |au )?\(song)(?: suivante?)?|passe (?:a )?(?:la |le )?suivante?|change de \(song)") { return .next }
        if whole("precedente?|\(song) precedente?|(?:reviens|retourne) (?:a |au )?(?:la |le )?\(song) (?:precedente?|d'avant)") { return .previous }
        if whole("like(?: (?:ca|ce|cette))?(?: \(song))?|mets un like|j'(?:aime|adore)(?: bien)? (?:ce|cette) \(song)|ajoute(?: (?:ca|le|la|ce titre|cette chanson))? (?:aux|a mes) (?:favoris|titres aimes|likes)") { return .like }
        if whole("(?:c'est quoi|quel est) (?:ce|cette|le) \(song)(?: (?:qui (?:joue|passe)|la))?|qu'est[- ]ce (?:qui (?:joue|passe)|que j'ecoute)|c'est qui qui chante|j'ecoute quoi") { return .nowPlaying }

        if whole("(?:(?:c'est )?(?:a quelle heure|quand) (?:est|part|passe)? ?|c'est quoi )?(?:(?:le|les) )?(?:c'est )?prochains? (?:trains?|rer|transiliens?)(?: .+)?") {
            let from = group(" (?:a la gare de|en gare de|depuis|de|a) (.+?)(?= (?:pour|vers|direction) |$)")
            let toward = group(" (?:pour|vers|direction) (.+?)(?= (?:depuis|a partir de) |$)")
            return .trains(from: from, toward: toward)
        }

        if let rest = after("(?:(?:en |fais en |lance en )?(?:une )?tache de fond|lance une tache(?: de fond)?)(?: pour)?") { return .task(rest) }
        if let rest = after("(?:prends?) (?:une photo|ca en photo|ceci en photo)|nouvelle photo|capture (?:ca|ceci)") { return .photo(rest) }
        if whole("note ca") { return .photo("") }
        if let rest = after("j'ai une idee|nouvelle idee|(?:note|ajoute) une idee|idee") { return .idea(rest) }
        if let rest = after("prends? une note|prends en note|ajoute une note|nouvelle note|note que|note") { return .note(rest) }

        let asked = after("joue(?:[- ](?:moi|nous))?(?! a )")
            ?? after("(?:mets|met|lance)(?:[- ](?:moi|nous))?(?= (?:du |de la |de l'|des |un peu |la chanson |le titre |l'album |le son ))")
        if let asked {
            let article = "^(?:de l'|(?:du|de la|des|un peu de|la musique de|la chanson|le titre|l'album|le son|de)(?: |$))"
            var query = asked
            while let found = query.range(of: article, options: [.regularExpression, .caseInsensitive]) {
                query = String(query[found.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
            return query.isEmpty ? .resume : .play(query)
        }
        return nil
    }
}
