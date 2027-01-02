// Run by the build workflow (see .github/workflows/build.yml, "French trigger words").
import Foundation

func check(_ ok: Bool, _ what: String) {
    if !ok { fatalError("FAILED: \(what)") }
}

for text in ["C'est quoi ça ?", "c’est quoi", "Regarde", "Tu vois ce truc ?", "Éteins cette lampe",
             "Qu'est-ce qu'il y a devant moi ?", "Prends une photo", "Comment ça s'appelle ?", "what is this"] {
    check(HomeAssistantClient.pointsAtSomething(text), "should look: \(text)")
}
for text in ["Comment ça va ?", "Ça marche, merci", "Quelle heure est-il ?", "C'est ça",
             "Le prochain train à Meaux"] {
    check(!HomeAssistantClient.pointsAtSomething(text), "should not look: \(text)")
}

check(WakeWord.strip("Dis Argos, c'est quoi ça", word: "Argos") == "C'est quoi ça", "Dis Argos + question")
check(WakeWord.strip("dis argo quelle heure", word: "Argos") == "Quelle heure", "misheard name")
check(WakeWord.strip("Argos", word: "Argos") == "", "name alone")
check(WakeWord.strip("Bonjour à tous", word: "Argos") == nil, "no name")
check(WakeWord.strip("Hey Claude, lights", word: "Claude") == "Lights", "English still works")
print("Words: OK")

// Voice commands the phone handles itself.
func expect(_ said: String, _ intent: Intent?) {
    let got = Intent.parse(said)
    precondition(got == intent, "« \(said) » gave \(String(describing: got)) instead of \(String(describing: intent))")
}
expect("Note que j'ai payé la facture.", .note("j'ai payé la facture"))
expect("note", .note(""))
expect("Prends une note : rappeler Élodie", .note("rappeler Élodie"))
expect("Notre train est à l'heure ?", nil)
expect("J’ai une idée, un clip en noir et blanc", .idea("un clip en noir et blanc"))
expect("Prends une photo.", .photo(""))
expect("Prends ça en photo, le menu", .photo("le menu"))
expect("Note ça", .photo(""))
expect("Joue Ninho", .play("Ninho"))
expect("Joue-moi du PNL", .play("PNL"))
expect("Mets-moi la chanson Au DD", .play("Au DD"))
expect("Joue Damso", .play("Damso"))
expect("Lance l'aspirateur", nil)
expect("Mets la musique en pause", .pause)
expect("Pause", .pause)
expect("Reprends la musique", .resume)
expect("Chanson suivante", .next)
expect("Passe à la suivante", .next)
expect("Passe au titre suivant", .next)
expect("J'aime cette chanson", .like)
expect("C'est quoi ce titre ?", .nowPlaying)
expect("C'est quoi ça ?", nil)
expect("C'est quoi le prochain train à Meaux ?", .trains(from: "Meaux", toward: nil))
expect("Prochain train à Meaux", .trains(from: "Meaux", toward: nil))
expect("Prochain train pour Paris", .trains(from: nil, toward: "Paris"))
expect("À quelle heure est le prochain RER de Chelles vers Haussmann", .trains(from: "Chelles", toward: "Haussmann"))
expect("Quand est le prochain train depuis Lagny vers Paris Est ?", .trains(from: "Lagny", toward: "Paris Est"))
expect("Les prochains trains", .trains(from: nil, toward: nil))
expect("En tâche de fond, compare trois forfaits", .task("compare trois forfaits"))
expect("Quelle heure est-il ?", nil)

let prim = """
{"Siri":{"ServiceDelivery":{"StopMonitoringDelivery":[{"MonitoredStopVisit":[
 {"MonitoredVehicleJourney":{"LineRef":{"value":"STIF:Line::C01730:"},"DestinationName":[{"value":"Gare de l'Est"}],
  "MonitoredCall":{"ExpectedDepartureTime":"2026-12-29T14:47:00.000Z","DepartureStatus":"cancelled"}}},
 {"MonitoredVehicleJourney":{"LineRef":{"value":"STIF:Line::C01730:"},"DestinationName":[{"value":"Château-Thierry"}],
  "MonitoredCall":{"ExpectedDepartureTime":"2026-12-29T14:32:00Z","DeparturePlatformName":{"value":"2"}}}},
 {"MonitoredVehicleJourney":{"MonitoredCall":{"ExpectedArrivalTime":"2026-12-29T14:00:00Z"}}}
]}]}}}
"""
let trains = Departure.parse(Data(prim.utf8))!
precondition(trains.map(\.destination) == ["Château-Thierry", "Gare de l'Est"], "departures: \(trains)")
precondition(trains[0].line == "C01730" && trains[0].platform == "2" && !trains[0].cancelled)
precondition(trains[1].cancelled)
precondition(Departure.parse(Data("{}".utf8)) == nil)
print("Intents and departures: OK")

// The settings a personal copy carries apply once, and a broken file changes nothing.
var perso = ClaudeConfig()
let mine = Data(#"{"stamp":"a","host":"box.ts.net","port":18790,"token":"abc"}"#.utf8)
precondition(perso.apply(perso: mine, after: nil) == "a" && perso.gatewayHost == "box.ts.net" && perso.channelToken == "abc")
perso.gatewayHost = "other.ts.net"
precondition(perso.apply(perso: mine, after: "a") == nil && perso.gatewayHost == "other.ts.net")
precondition(perso.apply(perso: Data("{}".utf8), after: nil) == nil && perso.gatewayHost == "other.ts.net")
print("Personal settings: OK")

// The log is visible in the Files app: no token in it, and no words unless asked.
check(FileLog.redact("GET http://box:18790/files/a.mp3?token=abc123&x=1 failed") ==
      "GET http://box:18790/files/a.mp3?token=‹hidden›&x=1 failed", "token hidden in a URL")
check(FileLog.redact("claudevision://setup?host=box&token=abc123") == "claudevision://setup?host=box&token=‹hidden›", "token at the end")
check(FileLog.redact("no secret here") == "no secret here", "ordinary line untouched")
UserDefaults.standard.removeObject(forKey: "logSpeech")
check(FileLog.words("bonjour") == "‹7 chars›", "words not written by default")
UserDefaults.standard.set(true, forKey: "logSpeech")
check(FileLog.words("bonjour") == "\"bonjour\"", "words written when asked")
UserDefaults.standard.removeObject(forKey: "logSpeech")
print("Log privacy: OK")
