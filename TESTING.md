# Tester Argos

## Automatique

Serveur (n'importe quelle machine avec Bun) :

```bash
cd ClaudeVision/channel && bun install --frozen-lockfile && bun test
```

`e2e.test.ts` fait passer une question d'un téléphone simulé à une session MCP simulée, et la réponse en retour. Il ne lance pas le vrai Claude Code.

iPhone : l'action **Build Argos** (GitHub → Actions) teste les mots-clés, les commandes, les réglages et le masquage du journal, compile l'app sans la signer et photographie les écrans au simulateur. Rien de cela ne touche aux lunettes.

`ai/ai.test.ts` vérifie le routage et le budget contre une fausse API : aucun appel payant. `UPDATE_SAMPLE=1 bun test e2e` refait `ios/Tests/usage.json`, l'exemple de rapport que les tests de l'app lisent.

## Inventaire du serveur

Sur le serveur, en SSH (le script ne modifie rien) :

```bash
curl -fsSLO https://raw.githubusercontent.com/LeVraiLunatix/argos/claude/modest-johnson-u7ob0b/vps/audit.sh
sudo bash audit.sh | tee argos-audit.txt
```

La sortie ne contient ni jeton, ni journal, ni identifiant d'instance, et masque les adresses publiques. Relis-la avant de la partager.

## Sur le matériel

La mise en route est dans [docs/PREUVE.md](docs/PREUVE.md). Vérifications propres à la phase 1 :

| Essai | Attendu |
|---|---|
| Mettre à jour l'app déjà installée | la connexion au serveur reste configurée |
| Serveur : `sudo systemctl stop argos`, attendre 3 minutes, `start` | la pastille repasse au vert seule, en 30 s environ après le retour |
| Parler sans mot d'activation, puis ouvrir `visionclaude.log` | seulement des longueurs (`‹12 chars›`), aucune phrase |
| Réglages → « Consigner ce qui est dit », reparler | les phrases apparaissent |
| Une question avec réponse vocale du serveur | son lu comme avant |
| Siri : « Noter avec Argos », puis une phrase | « Noté. », et la note est dans Modules → Capture |
| Siri : « Prochain train avec Argos » (gare et clé réglées) | les deux prochains trains, sans ouvrir l'app |
| Siri : « Demander à Argos » | l'app s'ouvre sur l'assistant et écoute |
| Capture → partager une photo → Enregistrer l'image | demande l'accès à Photos, puis l'image y est |
| « Quelle heure est-il », « combien font 12 fois 15 », « batterie » | réponse immédiate, même serveur arrêté |
| « Lis-moi ça » devant un texte | le texte est lu, sans serveur |
| « Mode hors ligne », puis une question | le modèle de l'iPhone répond, ou dit qu'il n'est pas disponible |
| Avec une clé API : une question, puis Modules → Intelligence | la dépense augmente d'une fraction de centime |
| « Avec Sonnet, … » sans l'avoir autorisé | refus, sans dépense |
| Intelligence → couper les requêtes payantes, reposer une question | aucune dépense ; l'iPhone répond ou dit pourquoi |
| Intelligence → vision en direct, regarder deux scènes, dire « stop » | une phrase par changement, bandeau visible, caméra éteinte après |

Mise à jour du serveur (après fusion sur `main`) : `git -C ~/argos-setup pull && sudo bash ~/argos-setup/vps/install.sh`.
Retour arrière : `sudo -u argos -H git -C /home/argos/argos checkout 415ab04 && sudo systemctl restart argos` ; avant la mise à jour suivante, `sudo -u argos -H git -C /home/argos/argos checkout main`.
