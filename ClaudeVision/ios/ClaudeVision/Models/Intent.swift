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
    // Free on the phone: none of these reaches the server.
    case time, date, battery, volume, stop, readText, spending, paidOff
    case calculate(Double)
    case profile(String)   // "offline", "economy", "balanced" or "performance"
    case open(String)      // an app, by the name below

    /// The apps "ouvre …" knows, and the address that opens each one.
    static let apps = ["plans": "maps://", "musique": "music://", "apple music": "music://", "spotify": "spotify://",
                       "youtube": "youtube://", "whatsapp": "whatsapp://", "instagram": "instagram://"]

    /// "12 fois 15", "20 % de 80": the result, or nil when it is not plain arithmetic.
    static func calculation(_ said: String) -> Double? {
        var text = " \(said) "
        let words = [("(?<=\\d)[ \u{00A0}\u{202F}](?=\\d{3}(?!\\d))", ""), (" virgule ", "."), ("(?<=\\d),(?=\\d)", "."),
                     (" (?:multiplie par|fois|x) |×", " * "), (" (?:divise par|sur) |÷", " / "), (" plus ", " + "),
                     (" moins |−", " - "), ("(?:%| pour ?cent) (?:de|d') ?", " p ")]
        for (pattern, symbol) in words {
            text = text.replacingOccurrences(of: pattern, with: symbol, options: .regularExpression)
        }
        for symbol in ["+", "-", "*", "/"] { text = text.replacingOccurrences(of: symbol, with: " \(symbol) ") }
        let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard parts.count >= 3, parts.count % 2 == 1, let first = Double(parts[0]) else { return nil }
        // Multiplications and percentages first, then the sum of what is left.
        var terms = [first]
        for i in stride(from: 1, to: parts.count, by: 2) {
            guard let value = Double(parts[i + 1]) else { return nil }
            switch parts[i] {
            case "*": terms[terms.count - 1] *= value
            case "/": guard value != 0 else { return nil }; terms[terms.count - 1] /= value
            case "p": terms[terms.count - 1] *= value / 100
            case "+": terms.append(value)
            case "-": terms.append(-value)
            default: return nil
            }
        }
        let total = terms.reduce(0, +)
        return total.isFinite ? total : nil
    }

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

        if whole("stop|tais[- ]toi|chut|silence|arrete(?: de parler)?|annule(?: (?:ca|la demande))?|laisse tomber") { return .stop }
        if whole("quelle heure (?:est[- ]il|il est)|il est quelle heure|donne[- ]moi l'heure") { return .time }
        if whole("(?:on est |c'est |nous sommes )?quel jour(?: est[- ]on| sommes[- ]nous| on est)?|quelle (?:est la )?date(?: (?:d'aujourd'hui|est[- ]on|sommes[- ]nous))?|on est le combien") { return .date }
        if whole("(?:(?:quel(?:le)? est )?(?:le )?niveau de |(?:il (?:me )?reste |j'ai )?combien de )?(?:la |ma )?batterie(?: (?:il (?:me )?reste|reste[- ]t[- ]il|des lunettes|de l'iphone|du telephone))?|combien (?:me )?reste[- ]t[- ]il de batterie") { return .battery }
        if whole("(?:monte|augmente|baisse|diminue) (?:le )?(?:volume|son)|(?:parle )?(?:plus|moins) fort") { return .volume }
        if whole("lis(?:[- ]moi)? (?:ca|ceci|ce texte|le texte|ce panneau|cette affiche|ce menu|cette etiquette|cette page|ce qui est (?:ecrit|marque))|qu'est[- ]ce (?:qui est|qu'il y a d') ?(?:ecrit|marque)(?: (?:la|ici|dessus))?|(?:c'est )?(?:ecrit|marque) quoi(?: (?:la|ici|dessus))?") { return .readText }
        if whole("(?:(?:c'est quoi|quel est) )?(?:mon )?budget(?: (?:restant|du mois|ce mois[- ]ci))?|combien (?:j'ai|ai[- ]je) (?:deja )?depense(?: ce mois(?:[- ]ci)?)?|il me reste combien de budget") { return .spending }
        if whole("(?:coupe|desactive|bloque|arrete) (?:les )?(?:requetes payantes|depenses)|arrete de depenser") { return .paidOff }
        if let mode = group("^(?:(?:passe|mets[- ]toi|mets|active) (?:en |le |au )?)?mode (hors[- ]ligne|economie|economique|equilibre|performance)$") {
            let name = mode.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
            return .profile(name.hasPrefix("hors") ? "offline" : name.hasPrefix("econom") ? "economy"
                            : name.hasPrefix("equi") ? "balanced" : "performance")
        }
        if let app = group("^(?:ouvre|lance) (?:l'app(?:lication)? )?(plans|spotify|youtube|whatsapp|instagram|apple music|musique)$") {
            return .open(app.lowercased())
        }
        let sum = plain.replacingOccurrences(of: "^(?:(?:dis[- ]moi )?(?:combien (?:font|fait|ca fait)|calcule|c'est combien) )", with: "", options: .regularExpression)
        if sum.first?.isNumber == true, let result = calculation(sum) { return .calculate(result) }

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
