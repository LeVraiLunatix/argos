# Feuille de route

Chaque étape est petite, testée, et laisse l'app utilisable. Les étapes « matériel » ne sont closes qu'après essai sur tes lunettes.

## Phase 1 — Stabiliser (en cours)

- [x] Relevé du dépôt, des licences et des capacités
- [x] Serveur : plus de réponse bloquée par la synthèse vocale, audio purgé, jeton comparé en temps constant, entrées validées
- [x] Test de bout en bout : session MCP simulée ↔ serveur ↔ téléphone simulé
- [x] iPhone : paroles hors du journal par défaut, reconnexion sans abandon, clé ElevenLabs au trousseau
- [x] Script d'inventaire du serveur (`vps/audit.sh`)
- [ ] Essais matériels de [TESTING.md](TESTING.md)

## Phase 2 — Argos Cloud, socle (après l'inventaire du serveur)

Service `argos-cloud` **à côté** de l'existant, qui reste le chemin par défaut.

- [ ] Nouvel utilisateur et unité systemd durcie, limites mémoire et CPU adaptées à la machine (ARM64 si Ampere)
- [ ] HTTPS et WSS par `tailscale serve`, sans port public
- [ ] Jumelage : un jeton par appareil, haché, révocable ; limite de débit
- [ ] Protocole v2 : flux, annulation, reprise après coupure
- [ ] Fournisseur « claude-code » qui réutilise le serveur existant sans le modifier
- [ ] Santé, métriques, journaux JSON, déploiement avec contrôle de santé et retour arrière

## Phase 3 — IA et voix

- [x] Routeur Claude sur le serveur existant : Haiku, Sonnet sur demande, budget, suivi des coûts ([docs/BUDGET.md](docs/BUDGET.md))
- [ ] Essais avec une vraie clé : coût, latence, qualité
- [ ] Autres fournisseurs, repli
- [ ] Client du protocole v2 dans l'app, avec repli automatique sur le chemin actuel
- [ ] Synthèse en flux, interruption par la voix, détection de la langue
- [x] Raccourcis et App Intents (à essayer sur l'iPhone)
- [x] Modèle Apple sur l'appareil pour le hors ligne (à essayer sur l'iPhone)

## Phase 4 — Lunettes et médias

- [ ] SDK DAT 1.2.0, puis interface `GlassesEngine` et matrice des capacités dans l'app
- [ ] Tests avec MockDeviceKit (session, caméra, refus d'autorisation, chaleur, batterie)
- [ ] « Hey Meta, start Argos » (expérimental, approbation Meta)
- [ ] Galerie : import, export vers Photos, partage, doublons ; vidéo ; mémoire tampon « revoir »

## Phase 5 — Outils, actions, mémoire, automatisations

- [ ] Client MCP sur le serveur (stdio fait, HTTP à faire), droits par outil, historique, diagnostics
- [ ] Confirmation sur l'iPhone pour toute action sensible
- [ ] Mémoire chiffrée, explicite, consultable et effaçable
- [ ] Tâches et planifications côté serveur ; automatisations sur des déclencheurs réels
- [ ] APNs (si compte Apple payant)

## Phase 6 — Interface et finitions

- [x] Refonte des Réglages dans le style de l'app, retrait du code jamais atteint
- [ ] Accueil, Assistant, Direct, Galerie ; verre liquide ; accessibilité
- [ ] Diagnostics et mode développeur
- [ ] Traduction, concentration, briefing, musique, navigation, profils

## Phase 7 — Valider

- [ ] Mesures réelles (latences, mémoire, batterie), revue de sécurité, essais matériels complets

## Décisions qui t'attendent

1. Acheter du crédit API pour le chemin direct ? (Claude est le fournisseur retenu ; pas de compte Apple payant pour l'instant.)
3. Retrait du code hérité hors de l'app (`ClaudeVision/server`, `always-on`, `setup.sh`) ?
