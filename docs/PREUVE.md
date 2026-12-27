# Preuve technique : lunettes, iPhone, serveur

But : vérifier le projet presque tel quel avant de dessiner quoi que ce soit.
L'interface est encore celle d'origine (en anglais sur un iPhone en français).

## 1. Côté Meta (bloquant, une seule fois)

Depuis le 9 décembre 2026, le mode développeur exige un compte vérifié.

1. Sur [wearables.developer.meta.com](https://wearables.developer.meta.com/) : accepte les conditions, puis **Team → Verification** (pièce d'identité et selfie).
2. **Team → Members → Connect** : ajoute le compte Meta de tes lunettes et ouvre le lien reçu.
3. Mets à jour les lunettes et l'app Meta AI.
4. Dans Meta AI : **Réglages → Infos sur l'app**, touche 5 fois le numéro de version, active le **mode développeur**.
5. Éteins puis rallume les lunettes avec l'interrupteur.

Une seule app peut être enregistrée à la fois en mode développeur.

## 2. Compiler l'IPA

GitHub → dépôt `argos` → **Actions → Build Argos → Run workflow**, saisis ton Team ID.
Télécharge l'artefact `Argos-ipa` (un zip) et décompresse-le dans l'app Fichiers.

## 3. Installer avec AltStore

- Compte Apple gratuit : 3 apps installées au maximum, AltStore comprise. Libère une place si besoin.
- AltServer doit tourner sur le PC, sur le même Wi-Fi que l'iPhone.
- Dans AltStore : **Mes apps → +**, choisis `Argos.ipa`.
- L'app expire après 7 jours si AltStore ne la rafraîchit pas.

## 4. Premier test : l'enregistrement (le risque principal)

AltStore renomme l'app en `com.lvnatixx.argos.<TeamID>`. Meta ne dit pas si cela gêne.

1. Ouvre Argos, puis **Settings → Connect Glasses via Meta AI**, et valide dans Meta AI.
2. Reviens dans Argos, choisis **Meta Ray-Ban** comme caméra.

**Si ça échoue, arrête-toi là** et envoie-moi le journal : app Fichiers → Sur mon iPhone → Argos → `visionclaude.log`, plus une capture de l'erreur.

## 5. Serveur

Installe d'abord **Tailscale** sur l'iPhone et connecte-toi. Puis, en SSH sur le VPS :

```bash
git clone https://github.com/LeVraiLunatix/argos.git ~/argos-setup
sudo bash ~/argos-setup/vps/install.sh
```

Le script :

- installe Tailscale (il ajoute ses règles au pare-feu) et te donne un lien de connexion, à ouvrir avec le même compte que l'iPhone ;
- crée un utilisateur `argos` sans sudo, avec Bun et Claude Code ;
- ajoute deux services : `argos` et son redémarrage à 4 h (heure de Paris).

Il ne touche ni aux autres services, ni au fuseau, ni au DNS du serveur. Au premier passage, il te demande de connecter Claude Code, puis de le relancer :

```bash
sudo -iu argos
cd ~/session && claude      # connexion, « faire confiance au dossier », puis /exit
exit
sudo bash ~/argos-setup/vps/install.sh
```

Enfin, affiche le QR qui configure l'app et scanne-le avec l'appareil photo de l'iPhone (il contient le token, ne le partage pas) :

```bash
sudo bash ~/argos-setup/vps/link.sh
```

## 6. À vérifier sur l'iPhone

Dans **Settings → Voice & Speech → Language**, choisis **Français**. « Dis Argos » n'existe pas encore : utilise le bouton des lunettes.

- [ ] Pastille verte (serveur joint), en Wi-Fi puis en 4G/5G.
- [ ] Un appui sur le bouton, une question : la réponse arrive dans les lunettes, en français.
- [ ] Deux appuis : la réponse décrit ce que tu regardes.
- [ ] Pareil, iPhone verrouillé dans la poche.

## Si quelque chose bloque sur le serveur

```bash
sudo journalctl -u argos -n 50
sudo -u argos tmux -L argos attach    # voir la session ; sortir avec Ctrl+B puis D
```

Pour tout arrêter : `sudo systemctl disable --now argos.service argos-restart.timer`.
