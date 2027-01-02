# Routage de l'IA et budget

Principe : gratuit quand c'est possible, Haiku quand il le faut, Sonnet seulement sur demande, et jamais au-delà du budget par les requêtes d'Argos.

## Trois niveaux

| Niveau | Quoi | Coût |
|---|---|---|
| 1. iPhone | heure, date, calculs, batterie, musique (Sona), notes, photos, trains, « ouvre … », « stop », profils, budget, lecture d'un texte (Apple Vision), modèle Apple quand il est disponible | 0 $ |
| 2. Haiku 5.5 (`claude-haiku-5-5`) | conversation, questions sur une image, traduction, outils simples | 0,10 $ en entrée et 0,50 $ en sortie par million de tokens |
| 3. Sonnet 5.6 (`claude-sonnet-5-6`) | « avec Sonnet, … », « réfléchis bien … », ou le bouton de l'écran Intelligence | 2 $ et 10 $ par million |

Sonnet est désactivé au départ. Il faut l'autoriser dans l'écran Intelligence, être en profil Équilibré ou Performance, **et** le demander.

## Mise en route

Sans clé API, **rien ne change** : les questions passent par la session Claude Code du serveur, avec ton abonnement.

Pour le chemin direct :

1. Crée une clé sur [platform.claude.com](https://platform.claude.com) et achètes-y du crédit (5 $ au minimum). L'API n'a pas d'offre gratuite, et un abonnement Claude Pro ne la comprend pas.
2. Mets le serveur à jour (`sudo bash vps/install.sh`).
3. Donne-lui la clé : `sudo bash vps/api-key.sh`, ou le champ « Clé API » de l'écran Intelligence.

La clé reste dans `~argos/.claude/channels/visionclaude/.env` (droits 600). La session Claude Code n'a pas le droit de lire ce fichier, et aucune adresse du serveur ne renvoie la clé. La variable s'appelle `ARGOS_ANTHROPIC_API_KEY` : sous le nom `ANTHROPIC_API_KEY`, Claude Code facturerait l'API à la place de l'abonnement.

« Claude Code, … » au début d'une phrase envoie cette demande à la session. Le réglage « Qui répond » y envoie tout.

## Profils

| | Hors ligne | Économie (défaut) | Équilibré | Performance |
|---|---|---|---|---|
| Modèle | aucun | Haiku | Haiku, Sonnet sur demande | modèle choisi sur le serveur, Haiku par défaut |
| Effort | | bas | moyen | moyen |
| Réponse au plus (tokens) | | 1 024 | 2 048 | 4 096 |
| Échanges gardés | | 6 | 12 | 30 |
| Grand côté des images | | 1 024 px | 1 568 px | 1 920 px |

## Le budget

- 5 $ par mois par défaut, remis à zéro le jour choisi (heure du serveur).
- Avant chaque requête, le serveur **réserve son coût maximal** (entrée majorée à un token par octet de texte, sortie au maximum autorisé), dans une transaction SQLite : deux requêtes simultanées ne peuvent pas prendre les mêmes centimes. La réservation est remplacée par le coût calculé à partir des chiffres renvoyés par l'API.
- Requête refusée par l'API : 0 $. Coupure en pleine réponse : entrée réelle et sortie au maximum. Aucune réponse du tout, ou serveur arrêté en cours de route : la réservation entière. Ces cas sont marqués « estimé ».
- 50 % : notification. 75 % : avertissement. 90 % : tout passe en Économie, Sonnet coupé. 100 % : plus aucune requête payante ; l'iPhone répond seul quand il le peut.
- Les notifications sont locales (pas d'APNs sans compte Apple payant). Elles partent quand une requête franchit le seuil.
- Bouton « Couper toutes les requêtes payantes » : appliqué par le serveur.
- Limites : 20 requêtes et 8 images par minute, 3 appels au modèle et 4 outils par question, 40 secondes.

## Économies de tokens

Consigne système courte, historique glissant puis résumé, photos jamais renvoyées, images réduites sur l'iPhone, cache des requêtes quand une suite est probable (à partir de 512 tokens), effort bas en Économie, même question répétée dans les 10 s payée une fois, traductions identiques gardées 24 h, annulation par « stop ».

## Vision en direct

Bouton explicite dans Intelligence, avec son prix estimé. Une image n'est envoyée (768 px) que si la scène a changé. Bandeau visible sur tous les écrans, voyant des lunettes allumé, arrêt après 5 minutes, à « stop », ou quand le serveur atteint 60 images ou 0,25 $ par séance.

## Outils MCP (chemin direct)

Rien par défaut, à part la recherche dans tes notes. Pour en ajouter, sur le serveur, `~argos/.claude/channels/visionclaude/mcp-tools.json` :

```json
{ "servers": [ { "name": "maison", "command": "/chemin/serveur-mcp", "args": [],
                 "tools": ["lire_etat"], "actions": ["allumer"] } ] }
```

Un outil de `tools` ne s'exécute que si son serveur le déclare en lecture seule (`readOnlyHint`). Un outil qui change quelque chose doit être nommé dans `actions`, et n'est alors jamais proposé avec une image : un texte placé devant la caméra ne doit pas pouvoir faire agir Argos. Il n'y a **pas encore de confirmation sur l'iPhone** : ne mets dans `actions` que ce que tu acceptes de voir déclenché par la voix.

## Tarifs

Relevés le 2 janvier 2027 sur la [page des tarifs](https://platform.claude.com/docs/en/about-claude/pricing), dans `ClaudeVision/channel/ai/pricing.json`. Ils ne se mettent pas à jour seuls. Pour les corriger sans mise à jour du code, copie le fichier en `~argos/.claude/channels/visionclaude/pricing.json` et modifie-le. Une table illisible ou un prix nul bloque les requêtes payantes.

## Ce que le budget ne garantit pas

- Il ne compte que les requêtes passées par ce chemin. La même clé utilisée ailleurs n'est pas vue : fixe aussi une limite de dépense dans la console Anthropic.
- La voix ElevenLabs du serveur est facturée à part et n'est pas comptée.
- La facture d'Anthropic fait foi ; un changement de tarif non reporté fausse les chiffres.
- Changer le jour de facturation change la période comptée.

## Vérifié, et non vérifié

Vérifié par des tests automatiques contre une **fausse** API sur la même machine : coûts, réservations simultanées, redémarrage, changement de mois, seuils, refus, coupure de flux, boucle d'outils, limites de vision, Sonnet non autorisé, table de tarifs fausse, droits des outils MCP.

**Non vérifié** : aucun appel payant n'a été fait. La latence, le coût réel, la qualité des réponses, le cache, le modèle Apple, la lecture de texte et la vision en direct restent à essayer avec ta clé et tes lunettes.
