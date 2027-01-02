# Argos

Une app iPhone pour mes lunettes **Ray-Ban Meta** : je leur parle, elles regardent quand je le demande, et la réponse de Claude revient dans l'oreille.

```
Lunettes ⇄ (Bluetooth) ⇄ app Argos sur l'iPhone ⇄ (Tailscale) ⇄ mon serveur ⇄ session Claude Code permanente
```

Projet personnel, partagé tel quel.

## Ce qu'elle fait

| Module | Ce qu'on dit | Serveur Argos requis |
|---|---|---|
| Assistant | « Dis Argos, c'est quoi ça ? » (avec photo), ou n'importe quelle question | oui |
| Capture | « note… », « idée… », « prends une photo » | non (envoi plus tard) |
| Sona | « joue… », « pause », « titre suivant », « j'aime cette chanson », « c'est quoi ce titre » | non |
| Transports | « prochain train à Meaux », « prochain train pour Paris » | non |
| Tâches de fond | « en tâche de fond… » | oui |

Le bouton des lunettes remplace le mot d'activation : un appui pour parler, deux pour montrer ce que tu regardes.

« Non requis » veut dire que le module marche quand le serveur Argos ne répond pas. Sona et les trains ont toujours besoin d'Internet.

## Installer l'app (sans Mac)

1. Installe [AltStore](https://altstore.io) sur l'iPhone, avec AltServer sur un PC.
2. Dans AltStore, ajoute la source : `https://github.com/LeVraiLunatix/argos/releases/latest/download/apps.json`
3. Installe **Argos**. Avec un compte Apple gratuit, AltStore doit la re-signer tous les 7 jours.

L'app publiée est compilée avec l'identifiant d'équipe Apple de l'auteur, que le SDK de Meta compare à la signature. Avec ton propre compte, compile ta version : dans l'onglet **Actions**, lance « Build Argos » avec ton Team ID.

Pour une copie déjà réglée sur ton serveur (sans rien taper), lance `sudo bash ~/argos-setup/vps/perso.sh` sur le serveur, télécharge le lien affiché avec Safari (Tailscale activé), puis dans AltStore : Mes apps, **+**, choisis le fichier. Une seule fois suffit : les mises à jour suivantes gardent les réglages. Ce fichier contient le jeton, ne le partage pas.

Dans l'app Meta AI, active le **mode développeur** (Réglages, puis touche plusieurs fois le numéro de version), puis autorise Argos depuis l'écran d'accueil.

## Installer le serveur

Sur un serveur Ubuntu, avec un compte Claude (abonnement ; une clé d'API est facultative, voir [docs/BUDGET.md](docs/BUDGET.md)) :

```bash
git clone https://github.com/LeVraiLunatix/argos.git ~/argos-setup
sudo bash ~/argos-setup/vps/install.sh
sudo bash ~/argos-setup/vps/link.sh   # lien et QR code à ouvrir sur l'iPhone
```

Installe aussi Tailscale sur l'iPhone, avec le même compte. Le serveur n'écoute que sur l'adresse Tailscale : aucun port n'est ouvert sur Internet.

Pour mettre à jour : `git -C ~/argos-setup pull && sudo bash ~/argos-setup/vps/install.sh`.

### Réglages facultatifs du serveur

Dans `/home/argos/.claude/channels/visionclaude/` (propriétaire `argos`) :

- `app.json` : `{"sonaURL": "https://ton-serveur-sona"}`, pour le module Sona.
- `glasses.usdz` : ton propre modèle 3D des lunettes, que l'app télécharge.
- Tâches de fond : crée une routine avec un déclencheur API sur [claude.ai/code/routines](https://claude.ai/code/routines), puis lance `sudo bash ~/argos-setup/vps/routine.sh`.

## Réglages dans l'app

- **Transports** : une clé gratuite [PRIM](https://prim.iledefrance-mobilites.fr) (1 000 demandes par jour).
- **Sona** : « Connecter Sona » affiche un code à autoriser depuis un appareil déjà connecté. Sona doit être ouvert sur l'appareil à piloter.

## Sécurité et vie privée

- Le jeton du serveur, la session Sona et la clé PRIM sont dans le trousseau iOS.
- La session Claude des lunettes tourne en `dontAsk` avec une liste blanche : elle peut répondre, lire les images reçues et les notes. Ni shell, ni écriture de fichiers, ni `bypassPermissions`.
- Les images envoyées à Claude sont effacées du serveur au démarrage suivant après 7 jours. Les notes et photos gardées restent sur ton serveur tant que tu ne les supprimes pas.
- Le jeton de la routine reste sur le serveur.
- Le journal de l'app (`visionclaude.log`, visible dans Fichiers) n'écrit ni ce qui est entendu ni les réponses, sauf avec « Consigner ce qui est dit » dans les Réglages.
- Aucun secret dans ce dépôt.

## Ce qui n'est pas vérifié

Le projet est compilé et testé automatiquement (mots-clés, serveur), et ses écrans sont photographiés dans le simulateur. Ce que seul un vrai appareil montre (bouton des lunettes, photo, écran verrouillé, 4G, Sona, trains avec une clé) reste à éprouver ; [docs/PREUVE.md](docs/PREUVE.md) donne la marche à suivre.

## Documents

[Architecture](ARCHITECTURE.md) · [Feuille de route](ROADMAP.md) · [Capacités](CAPABILITIES.md) · [Tests](TESTING.md) · [Journal des changements](CHANGELOG.md) · [Composants tiers](THIRD_PARTY_NOTICES.md)

## Licence et crédits

[MIT](LICENSE). Argos est un fork de [marqdomi/visionclaude-glasses](https://github.com/marqdomi/visionclaude-glasses), lui-même issu de [nathanbolda/visionclaude-glasses](https://github.com/nathanbolda/visionclaude-glasses) et de [VisionClaude](https://github.com/mrdulasolutions/visionclaude) par [@mrdulasolutions](https://github.com/mrdulasolutions). La documentation d'origine reste dans [README.es.md](README.es.md) (espagnol) et dans l'historique Git.

Police [Instrument Serif](https://github.com/Instrument/instrument-serif), licence [OFL](ClaudeVision/ios/ClaudeVision/Resources/Fonts/InstrumentSerif-OFL.txt). Horaires : [Île-de-France Mobilités](https://data.iledefrance-mobilites.fr).
