# Composants tiers

Argos est sous licence [MIT](LICENSE) (Copyright (c) 2026 MR Dula Solutions, texte d'origine conservé). C'est un fork de [marqdomi/visionclaude-glasses](https://github.com/marqdomi/visionclaude-glasses), issu de [nathanbolda/visionclaude-glasses](https://github.com/nathanbolda/visionclaude-glasses) et de [VisionClaude](https://github.com/mrdulasolutions/visionclaude), tous deux sous MIT.

## Dans l'app iPhone

| Composant | Version | Licence |
|---|---|---|
| [Meta Wearables Device Access Toolkit](https://github.com/meta/meta-wearables-dat-ios) (binaires) | 1.1.0 | **Non libre** : [Meta Wearables Developer Terms](https://wearables.developer.meta.com/terms) et règles d'usage. Ses propres composants tiers sont listés dans son fichier `NOTICE` |
| [Instrument Serif](https://github.com/Instrument/instrument-serif) | | [SIL OFL 1.1](ClaudeVision/ios/ClaudeVision/Resources/Fonts/InstrumentSerif-OFL.txt) |
| `Resources/glasses.usdz` | | ajouté par l'auteur d'Argos ; origine du modèle à confirmer |

## Sur le serveur (`ClaudeVision/channel`)

| Composant | Version | Licence |
|---|---|---|
| @anthropic-ai/sdk | 1.25.0 | Apache-2.0 |
| @modelcontextprotocol/sdk | 1.27.1 | MIT |
| qrcode | 1.5.4 | MIT |
| zod (tests) | voir `bun.lock` | MIT |
| @types/bun, @types/qrcode (développement) | voir `bun.lock` | MIT |

Dépendances transitives installées : licences MIT, ISC, BSD, Apache-2.0 (`@opentelemetry/api`) et Unlicense (`fast-sha256`) (relevé du 2 janvier 2027).

Les dépendances de la passerelle héritée `ClaudeVision/server`, non déployée, n'ont pas été contrôlées.

## Logiciels et services utilisés sans être redistribués

Claude Code, Bun, Tailscale, tmux sur le serveur ; ElevenLabs, Home Assistant, Île-de-France Mobilités, Sona et l'API d'Anthropic par le réseau, chacun sous ses propres conditions.

## Consultés sans reprise de code

| Projet | Licence |
|---|---|
| [Visor](https://github.com/macedonga/visor) | AGPL-3.0 : **aucun code repris**, et aucun ne doit l'être sans accord explicite |
| [visor-kit](https://github.com/macedonga/visor-kit) | Apache-2.0 |
| VisionClaude, visionclaude-glasses | MIT |
