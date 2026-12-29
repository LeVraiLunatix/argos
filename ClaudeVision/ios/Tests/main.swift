// Run by the build workflow: swiftc HomeAssistantClient.swift WakeWord.swift main.swift && ./words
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
