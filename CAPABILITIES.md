# Capacités : ce qui est possible, et à quel point c'est sûr

| Statut | Sens |
|---|---|
| **Pris en charge** | API publique et stable |
| **Expérimental** | API publique mais marquée instable ; développement et bêta seulement |
| **Impossible** | la plateforme l'interdit ou ne l'offre pas |
| **À vérifier** | non confirmé : doc non consultée, condition de compte, ou essai matériel nécessaire |

« Pris en charge » ne veut pas dire « essayé sur tes lunettes ». **Aucune fonction matérielle n'a encore été vérifiée sur appareil.**

## Lunettes (SDK Meta Device Access Toolkit)

Argos utilise la version 1.1.0 ; la 1.2.0 est sortie (17 décembre 2026). Les interfaces ont été lues dans les binaires de la 1.2.0.

| Fonction | Statut | Dans Argos | Remarque |
|---|---|---|---|
| Enregistrement, session, batterie, port, charnières, température | Pris en charge | oui | |
| Flux vidéo, photo dans le flux | Pris en charge | oui | |
| Photo autonome haute définition (`Camera.photo`) | Expérimental | non | pas de publication en production |
| Boutons et pavé tactile (`Inputs`) | À vérifier | oui | utilisé par le code actuel ; statut exact à relire |
| Son dans le flux caméra | Expérimental | non | |
| Reconnaissance vocale par les lunettes (`Speech`) | Expérimental | non | activation dans le portail Meta |
| « Hey Meta, start Argos » (`VoiceInvocationsStream`) | Expérimental | non | lance l'app ; **ne transmet pas la question**. Demande une approbation de Meta |
| « Hey Meta » répondu par ton IA | Impossible avec le SDK | non | voir plus bas |
| Capteurs de mouvement | Expérimental | non | |
| Vidéo par Wi-Fi Aware | Expérimental | non | iOS 26.5 et droits Apple |
| Lunettes simulées (MockDeviceKit) | Pris en charge | non | prévu pour les tests |
| Éteindre le voyant d'enregistrement | Impossible | | et jamais tenté |
| Publier l'app sur l'App Store avec des fonctions expérimentales | Impossible aujourd'hui | | |

### Connexion directe, sans le SDK (à la manière de Visor)

[Visor](https://github.com/macedonga/visor) parle le protocole des lunettes. Cela demande, d'après sa documentation, une connexion au compte Meta et un **changement de propriétaire** des lunettes, avec un protocole reconstitué. Son code est sous AGPL-3.0. **Non mis en œuvre et non prévu sans ton accord explicite.** L'architecture garde une interface commune pour qu'un autre mode de connexion reste possible.

## iPhone (iOS 26 et 27)

| Fonction | Statut | Remarque |
|---|---|---|
| Reconnaissance vocale sur l'appareil | Pris en charge | déjà utilisée |
| Écoute écran verrouillé tant que le micro tourne | Pris en charge | fonctionnement actuel |
| Mot d'activation quand l'app est fermée | Impossible | iOS ne le permet pas aux apps tierces |
| Siri, Raccourcis, App Intents | Pris en charge | fait ; à essayer sur l'iPhone, surtout avec une app installée par AltStore |
| Modèle Apple sur l'appareil (Foundation Models) | Pris en charge, iPhone compatible Apple Intelligence | fait ; à essayer sur l'iPhone |
| Texte dans l'image (Vision) | Pris en charge | fait ; à essayer avec les lunettes |
| Régler le volume du système | Impossible | iOS ne l'offre pas aux apps : geste sur la branche ou boutons |
| Ouvrir une autre app | Limité | par son adresse, et seulement quand Argos est à l'écran |
| Export vers Photos, partage | Pris en charge | à faire |
| Activités en direct | Pris en charge | mise à jour à distance : APNs |
| Calendrier, rappels (EventKit) | Pris en charge | avec autorisation |
| **Notifications push (APNs)** | Demande le programme Apple **payant** | impossible avec un Apple ID gratuit |
| Wi-Fi de l'accessoire (droits Hotspot) | Demande le programme payant | Bluetooth sinon |
| HomeKit, MusicKit, ShazamKit, WeatherKit | À vérifier | droits liés au type de compte |
| Télécharger et exécuter du code (extensions) | Impossible | extensions = descriptions de MCP et de raccourcis, pas de code |

## Sans ordinateur allumé

| Élément | État |
|---|---|
| Usage quotidien (app + serveur OCI) | aucun ordinateur nécessaire |
| **Installation par AltStore avec un compte gratuit** | AltServer sur un PC doit re-signer l'app **tous les 7 jours** : cela contredit l'objectif |
| Programme Apple payant (99 $/an) | supprime la re-signature hebdomadaire et ouvre APNs. **Décision à prendre, je ne l'engage pas** |
| SideStore (re-signature sur l'iPhone) | À vérifier |

## Serveur

| Fonction | Statut | Remarque |
|---|---|---|
| Session Claude Code persistante par « channel » | Expérimental (préversion) | en service dans le code actuel |
| Autorisation d'outils relayée au téléphone (`claude/channel/permission`) | Expérimental | Claude Code 2.1.234 ou plus |
| Serveurs MCP stdio et HTTP hébergés sur OCI | Pris en charge | à faire |
| API Anthropic, OpenAI, Gemini, Mistral, xAI, Groq, OpenRouter, Ollama | Pris en charge par clés d'API | à faire ; chaque API à vérifier à l'intégration |
| HTTPS et WSS sans port public (`tailscale serve`) | Pris en charge | certificats à activer sur le tailnet |
| Forme OCI, ARM64, ressources libres | À vérifier | lancer `vps/audit.sh` |
