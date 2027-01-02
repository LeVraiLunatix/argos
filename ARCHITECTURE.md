# Architecture d'Argos

Ce document décrit d'abord **ce qui existe** (relevé dans le code, au commit `415ab04`), puis **la cible**. Rien de la cible n'est présenté comme fait.

## 1. L'existant

### Vue d'ensemble

```
Ray-Ban Meta ──Bluetooth──▶ app iPhone ──Tailscale (WireGuard)──▶ serveur Ubuntu (OCI)
  image, boutons (SDK DAT)    SwiftUI                              └─ systemd : argos.service
  son (micro HFP, A2DP)       reconnaissance sur l'appareil            └─ tmux : claude (Claude Code)
                              commandes traitées sur place                  └─ MCP stdio : channel/server.ts
                                                                                 HTTP + WebSocket :18790
```

### Le trajet d'une question

1. `SpeechManager` écoute en continu (moteur audio jamais coupé pour survivre à l'écran verrouillé) et reconnaît sur l'iPhone.
2. `SessionViewModel` filtre par mot d'activation (« Dis Argos »), puis `Intent.parse` traite sur place : notes, idées, photos, musique (Sona), trains (PRIM), tâches de fond.
3. Le reste passe par Home Assistant si configuré, sinon par le serveur : WebSocket `/ws`, ou `POST /upload` pour une image de plus de 100 Ko. Une image est jointe si la phrase désigne quelque chose ou après un double appui.
4. `channel/server.ts` pousse le message dans la session Claude Code par une notification « channel » MCP.
5. Claude répond avec l'outil `reply` ; le serveur ajoute l'audio ElevenLabs s'il a une clé, et diffuse aux téléphones connectés.
6. L'app lit la réponse : audio du serveur (ElevenLabs), voix Home Assistant ou voix iOS.

### L'app iPhone (`ClaudeVision/ios`)

| Fichier | Rôle |
|---|---|
| `ViewModels/SessionViewModel.swift` | orchestrateur de tout l'état |
| `Services/RayBanManager.swift` | SDK Meta DAT 1.1.0 : enregistrement, session, caméra à la demande, boutons |
| `Services/SpeechManager.swift`, `AudioSessionManager.swift` | reconnaissance, synthèse, routage audio |
| `Services/ClaudeBridge.swift` | WebSocket, reconnexion, adresse maison ou extérieure |
| `Services/ArgosServer.swift`, `CaptureStore.swift` | réglages du serveur, notes et photos gardées même hors ligne |
| `Services/SonaClient.swift`, `TrainClient.swift`, `HomeAssistantClient.swift` | modules traités par le téléphone |
| `Models/Intent.swift`, `WakeWord.swift` | commandes et mot d'activation en français |
| `Views/` | quatre onglets (Accueil, Journal, Modules, Réglages) et l'écran assistant |

Secrets dans le trousseau : jeton du serveur, jeton Home Assistant, session Sona, clé PRIM.

### Le serveur (`vps/`, `ClaudeVision/channel`)

- `vps/install.sh` : utilisateur `argos` sans sudo, Bun, Claude Code, Tailscale, deux unités systemd. Le script précise que la machine héberge d'autres services et n'y touche pas.
- `vps/run.sh` : lance `claude` dans tmux, valide l'avertissement des « channels » de développement, sort si `/health` ne répond plus (systemd relance).
- `argos-restart.timer` : session neuve à 4 h (Europe/Paris). **La conversation ne survit donc pas à la nuit.**
- `vps/session/settings.local.json` : mode `dontAsk`, liste blanche ; ni shell, ni écriture, ni web ; secrets illisibles.
- `channel/server.ts` : le seul serveur réseau.

| Route | Accès | Rôle |
|---|---|---|
| `/ws`, `/upload`, `/message` | jeton | messages du téléphone |
| `/capture`, `/task`, `/app-config`, `/model` | jeton | notes, tâches de fond (routine Claude Code), réglages, modèle 3D |
| `/files/*`, `/activity`, `/log`, `/config/tts` | jeton | audio, journal, clé ElevenLabs |
| `/token`, `/setup-qr.svg` | boucle locale | configuration de l'app |
| `/health`, `/local-ip`, `/` | libre | état et page de statut |

État sur disque, sous `/home/argos/.claude/channels/visionclaude/` : jeton, `.env`, `captures/`, `inbox/` (images, 7 jours), `outbox/` (audio, 1 heure), `routine.json`. Il n'y a **pas de base de données** par défaut (SQLite facultatif pour un journal d'activité).

Authentification Claude : le Claude Code officiel, non modifié, connecté avec le compte du propriétaire. Aucune clé d'API.

### Réponses directes et budget (`ClaudeVision/channel/ai`)

Avec une clé API, `server.ts` ne passe plus les questions à la session Claude Code : `assistant.ts` appelle l'API Messages, `ledger.ts` réserve puis solde chaque requête dans `usage.db` (SQLite), `pricing.json` porte les tarifs, `tools.ts` les outils permis. Même service, même port, même jeton ; adresses `/ai/usage`, `/ai/settings`, `/ai/key`, `/ai/local`. Détails dans [docs/BUDGET.md](docs/BUDGET.md).

### Hérité, non utilisé par le déploiement

- `ClaudeVision/server/` : passerelle Express vers l'API Claude, du projet d'origine, jamais testée dans Argos.
- `ClaudeVision/always-on/`, `setup.sh`, `start.sh` : installation sur Mac ou Linux du projet d'origine.

Ils sont conservés ; leur retrait demande ton accord.

### Forces et faiblesses relevées

Forces : aucun port ouvert sur Internet, session Claude bridée, commandes locales utilisables sans serveur, photos et notes mises en file hors ligne.

Faiblesses :

| Sujet | État |
|---|---|
| Le serveur réseau vit **dans** la session Claude Code : si elle tombe ou n'est pas connectée au compte, tout tombe, y compris les notes | à corriger (Argos Cloud) |
| « Channels » Claude Code en préversion de recherche, chargés avec un drapeau de développement | risque à suivre |
| Un seul fournisseur d'IA, pas de réponse en flux | à faire |
| Un seul jeton, partagé et non révocable ; pas de limite de débit | à faire |
| HTTP et WS en clair dans le tunnel WireGuard | à faire (`tailscale serve`) |
| Pas d'interruption de la réponse par la voix | à faire |
| Réponse vocale : le texte attend l'audio complet | à faire (flux) |

## 2. La cible : Argos et Argos Cloud

Principe : **ajouter à côté, ne rien remplacer** tant que le nouveau n'est pas éprouvé.

```
iPhone (matériel, interface, audio, caméra, traitements sur l'appareil, mode hors ligne)
   │  WSS / HTTPS sur Tailscale (certificat ts.net, aucun port public)
   ▼
argos-cloud  (nouveau service Bun, utilisateur dédié, sans root)
   ├─ appareils : un jeton par appareil, haché, révocable ; limite de débit
   ├─ protocole : réponses en flux, annulation, reprise après coupure (numéros de séquence)
   ├─ routeur d'IA
   │     ├─ « claude-code » → channel/server.ts existant, inchangé
   │     ├─ API Anthropic, compatibles OpenAI, Gemini, Ollama (clés côté serveur)
   │     └─ repli si un fournisseur échoue
   ├─ outils : clients MCP (stdio hébergés ici, ou HTTP distants), liste blanche, confirmation
   ├─ mémoire : SQLite, contenu chiffré (AES-256-GCM), écriture explicite seulement
   ├─ tâches et planifications, notifications (APNs)
   └─ santé, métriques, journaux structurés, déploiement avec retour arrière
```

Décisions :

- **Le chemin actuel reste le défaut** jusqu'à ce que le nouveau passe les mêmes essais. Revenir en arrière = arrêter un service.
- **Claude Code** : on garde le binaire officiel et ta connexion. Les autres fournisseurs, et tout usage de l'Agent SDK, passent par des clés d'API ([politique d'Anthropic](https://code.claude.com/docs/en/legal-and-compliance)). Un abonnement grand public ne donne pas accès à une API.
- **Outils MCP** : un contenu vu par la caméra ou renvoyé par un outil est une donnée, jamais une consigne ; toute action visible de l'extérieur demande une confirmation sur l'iPhone.
- **Hors ligne** : notes, photos, commandes locales, et à terme le modèle Apple sur l'appareil, continuent sans serveur.
- **Dimensionnement** : décidé après `vps/audit.sh`. Aucune ressource OCI payante sans ton accord.
