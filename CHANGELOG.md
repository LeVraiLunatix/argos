# Journal des changements

## Non publié

### Ajouté
- `vps/audit.sh` : inventaire du serveur, en lecture seule.
- Réglage « Consigner ce qui est dit ».
- Test de bout en bout du serveur.
- `ROADMAP.md`, `CAPABILITIES.md`, `THIRD_PARTY_NOTICES.md`, `TESTING.md`.

### Modifié
- `ARCHITECTURE.md` réécrit : l'existant réel, puis la cible avec Argos Cloud.
- La reconnexion au serveur n'abandonne plus après 8 essais ; attente de 30 s au plus.
- La clé ElevenLabs passe au trousseau (migration automatique).

### Corrigé
- Une réponse ne reste plus bloquée si ElevenLabs ne répond pas.
- L'audio des réponses ne s'accumule plus sur le serveur.
- `/message` répond 400 à un corps illisible.

### Sécurité
- Le journal de l'app, visible dans Fichiers, n'écrit plus par défaut ce qui est entendu (y compris sans mot d'activation), dit ou lu dans un code ; les jetons des adresses sont masqués.
- Jeton comparé en temps constant ; `/config/tts` refuse une clé pouvant ajouter des réglages à `.env`.
