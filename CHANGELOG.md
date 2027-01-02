# Journal des changements

## Non publié

### Ajouté
- Avec une clé API sur le serveur : réponses directes de Claude (Haiku 5.5 ; Sonnet 5.6 seulement sur demande) sous un budget mensuel de 5 $ par défaut. Sans clé, rien ne change. Voir [docs/BUDGET.md](docs/BUDGET.md).
- Écran Intelligence : dépenses réelles, budget, profils, arrêt d'urgence, vision en direct.
- Commandes gratuites sur l'iPhone : heure, date, calculs, batterie, « lis-moi ça », « ouvre … », « stop », profils, budget.
- Mode hors ligne, avec le modèle Apple quand l'iPhone l'a.
- `vps/api-key.sh`.
- `vps/audit.sh` : inventaire du serveur, en lecture seule.
- Réglage « Consigner ce qui est dit » ; partage et effacement du journal depuis les Réglages.
- Test de bout en bout du serveur.
- Siri et Raccourcis : « Demander à Argos », « Noter avec Argos », « Prochain train avec Argos ».
- `ROADMAP.md`, `CAPABILITIES.md`, `THIRD_PARTY_NOTICES.md`, `TESTING.md`.

### Modifié
- `ARCHITECTURE.md` réécrit : l'existant réel, puis la cible avec Argos Cloud.
- La reconnexion au serveur n'abandonne plus après 8 essais ; attente de 30 s au plus.
- Écran Réglages refait dans le style des autres écrans, en français.
- Le code que rien n'atteignait est retiré (branche `menage/code-mort`) : modes de vision, caméra de l'iPhone, moteur ElevenLabs du téléphone, mode passerelle.

### Corrigé
- Une réponse ne reste plus bloquée si ElevenLabs ne répond pas.
- L'audio des réponses ne s'accumule plus sur le serveur.
- `/message` répond 400 à un corps illisible.
- Enregistrer dans Photos une image partagée depuis l'app ne devrait plus la faire planter (autorisation manquante).

### Sécurité
- Le journal de l'app, visible dans Fichiers, n'écrit plus par défaut ce qui est entendu (y compris sans mot d'activation), dit ou lu dans un code ; les jetons des adresses sont masqués.
- Jeton comparé en temps constant ; `/config/tts` refuse une clé pouvant ajouter des réglages à `.env`.
