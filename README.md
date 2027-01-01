# Helmet Wallpaper 3D — macOS Live Metal Wallpaper

Fond d'écran animé **3D natif SceneKit + Metal** pour macOS (Apple Silicon), réactif en temps réel à la musique système (CoreAudio Process Tap, zéro driver virtuel), au mouvement du curseur et au multi-écrans ProMotion / Ultrawide.

<p align="center">
  <img src="docs/screenshots/dj.png" width="32%" alt="Casque DJ V.IA" />
  <img src="docs/screenshots/poupou.png" width="32%" alt="Poupou DJ Glacier" />
  <img src="docs/screenshots/pop.png" width="32%" alt="Pop Framboise" />
</p>
<p align="center">
  <img src="docs/screenshots/drop_the_bass.png" width="48%" alt="DROP THE BASS sur un drop exceptionnel" />
</p>

---

## Télécharger et installer

[**Télécharger HelmetWallpaper.dmg**](https://github.com/ArtheaConsulting/helmet-wallpaper-macos/releases/latest/download/HelmetWallpaper.dmg) · [Notes de version](https://github.com/ArtheaConsulting/helmet-wallpaper-macos/releases/latest)

Sur un Mac Apple Silicon équipé de macOS 14.2 ou ultérieur, ouvrez le DMG et glissez **HelmetWallpaper** dans **Applications**. L’app se pilote depuis la barre des menus.

La version 1.2.2 porte une signature ad hoc et n’est pas notariée par Apple. macOS peut bloquer son ouverture.

## Réglages

La fenêtre redimensionnable regroupe les réglages en six rubriques. Dans **Personnages**, choisissez un écran, puis un casque. Les couleurs de Poupou et de Pop se règlent sous les portraits. Le sélecteur d’écran de la rubrique **Audio et basses** permet de personnaliser l’égaliseur.

![Les réglages des personnages](docs/screenshots/settings.png)

## Fonctionnalités principales

### 4 personnages 3D PBR haute finition
- **Casque DJ (V.IA)** : coque obsidienne laquée, biseaux titane/carbone, visière double couche (matrice LED encastrée + verre fumé Fresnel réfléchissant les LEDs), anneaux d'oreilles lumineux.
- **Casque Chanteuse (V.IA)** : visière panoramique, yeux LED rosés, chouchou rose et queue de cheval 3D animée par physique ressort/pendule GPU.
- **Poupou DJ & Pop (Sugar Pop Run)** : **10 saveurs officielles** (*Glacier, Framboise, Bleu électrique, Bubble-gum, Cerise, Menthe, Citron, Mandarine, Violette, Grenadine*) avec transition fluide en temps réel sur GPU.

### Audio temps réel & Equalizer haute précision
- **Capture audio système native macOS 14.2+** via CoreAudio Process Tap (aucun driver BlackHole/Loopback nécessaire) ou micro.
- **FFT 2048 points (`vDSP`) sur 64 bandes logarithmiques** (`35 Hz → 16 kHz`) avec compensation de pente spectrale pour distinguer nettement basses, voix, synthés et cymbales.
- **Ondes de choc 3D sur les oreilles** pilotées par les attaques de graves (environ 36–95 Hz). La détection compare leur énergie à celle du reste du spectre sur plusieurs fenêtres. La texture est réglable de *Net / Laser* à *Diffus / Voluptueux*.
- **Détection adaptative des drops**. Le détecteur suit les graves (environ 36–95 Hz) et leur composante la plus profonde. Il compare les 105 dernières millisecondes aux secondes précédentes, indépendamment de la sensibilité visuelle. Tous les écrans partagent la même analyse audio.

### Réactions des casques

Dans **Réglages → Audio → Drops**, les trois boutons d’aperçu permettent d’essayer les animations sans musique. Les aperçus manuels ne modifient pas les seuils de détection.

| Casque | Expression et mouvement | Messages en alternance |
|---|---|---|
| DJ | Chevrons, bref décalage des LED et coup de tête | BASS · BOOM · MAX |
| Chanteuse | Cœurs qui battent et balancement de la tête | YEAH · OH! · HEY! |
| Poupou | Étoiles qui rebondissent en alternance | POP! · WOW · YAY! |
| Pop | Étoiles rebondissantes et tête qui se balance | HYPE · KICK · OMG |

![Pop affiche ses étoiles puis le message KICK](docs/screenshots/pop-drops.png)

Un retour modéré des graves anime les yeux pendant deux temps. Sur un gros drop, chaque casque joue une séquence de quatre temps avec son propre message. Les mouvements respectent le réglage de rotation de la tête. Les ondes suivent toujours les impacts de basses.

**« DROP THE BASS »** est réservé aux drops exceptionnels. Sur une attaque déjà confirmée, les graves doivent représenter au moins 70 % de la puissance du mix et atteindre trois fois la puissance moyenne du mix précédent. La phrase ne peut revenir qu’après 45 secondes d’analyse audio. Les autres gros drops restent espacés d’au moins huit secondes. Si vous désactivez la phrase, le casque conserve sa réaction personnelle tant que les expressions sont activées.

### Multi-écrans, ProMotion & Ultra-basse consommation
- **1 personnage, 1 saveur et 1 style d'equalizer distincts par écran** + **Mode Duo complice** (les personnages sur deux écrans se jettent des regards et des clins d'œil).
- **Support ProMotion 120 Hz, 180 Hz & Ultrawide 21:9 / 32:9** : `CADisplayLink` matériel par dalle calé sur `30` ou `60 fps` VSync (diviseurs exacts sans saccade) + halo d'arrière-plan studio plein écran configurable.
- **Conçu pour tourner toute la journée sans y penser** :
  - **Pause automatique** du rendu sur chaque écran où le casque est masqué.
  - **Repos entre les animations**. En mode Vivant, après huit secondes sans signal audio ni mouvement du pointeur, les grands mouvements automatiques cessent. Les clignements restent actifs. Le mode Autonome conserve les regards spontanés.
  - **Mode Éco Batterie auto** + réactions batterie (alerte *Rouge Sanction* sous 20 % et animation verte de remplissage au branchement) + **Mode Nuit auto (21h30–7h)**.
  - **Presets personnalisés**, rotation surprise de saveurs et raccourcis globaux optionnels (`⌥⌘P`, `⌥⌘C`, `⌥⌘R`).

---

## Prérequis

- **macOS 14.2+** (Sonoma / Sequoia / Tahoe) sur **Apple Silicon (`arm64`)**
- **Xcode Command Line Tools** (`xcode-select --install`) pour compiler

---

## Compiler & Lancer

```bash
# 1. Compiler et signer l'application (.app)
./App/build.sh

# 2. Lancer l'application
open HelmetWallpaper.app
```

### Tester la détection audio

```bash
./Tests/run.sh
./Tests/run.sh --bench
```

Les tests injectent des signaux synthétiques à 44,1, 48 et 96 kHz dans le moteur audio sans ouvrir le micro. Le banc de mesure chronomètre le traitement hors ligne à 48 kHz, de l’entrée du tampon à la lecture des résultats, sans capture ni rendu 3D.

### Créer l'installeur `.dmg`

```bash
./App/package_dmg.sh
# Génère HelmetWallpaper.dmg (~10 Mo)
```

### Déployer sur un autre Mac via SSH

```bash
./App/deploy_remote.sh --build --with-prefs utilisateur@adresse-ip
```

---

## Autorisation audio système

Au premier lancement en mode **Système**, macOS demande l'autorisation d'accès à l'audio système (*Réglages Système → Confidentialité et sécurité → Enregistrement audio système uniquement*).

> **Astuce développeur :** pour conserver l'autorisation entre deux recompilations locales, créez un certificat auto-signé nommé **`HelmetWallpaper Local`** dans *Trousseau d'accès* — [`App/build.sh`](App/build.sh) le détecte automatiquement.

---

## Architecture du projet

```text
App/
├── Sources/
│   ├── main.swift                   # Point d'entrée NSApplication
│   ├── AppDelegate.swift            # Barre des menus, préférences, raccourcis, lancement session
│   ├── WallpaperWindowManager.swift # Fenêtres desktop multi-écrans, CADisplayLink VSync, auto-pause
│   ├── HelmetSceneRenderer.swift    # Moteur 3D PBR SceneKit/Metal, shaders, matrice LED, physique cheveux
│   ├── AudioCaptureEngine.swift     # CoreAudio Process Tap, FFT vDSP et détection des kicks
│   ├── DropDetector.swift           # Analyse du retour des basses commune à tous les écrans
│   ├── DropReaction.swift           # Expressions, messages et gestes synchronisés par casque
│   ├── SugarPopFlavors.swift        # 10 palettes Sugar Pop Run & interpolation GPU
│   ├── SettingsView.swift           # Interface SwiftUI de réglages & presets personnalisés
│   ├── CharacterIcons.swift         # Icônes vectorielles dynamiques barre des menus
│   └── GlobalHotkeyManager.swift    # Raccourcis clavier globaux Carbon (optionnels)
├── Resources/
│   ├── Helmet3D.bin                 # Maillage H3D3 optimisé + AO raytracé (Casque DJ)
│   ├── SingerHelmet3D.bin           # Maillage H3D3 optimisé + AO raytracé (Casque Chanteuse)
│   ├── PoupouHelmet3D.bin           # Maillage H3D3 optimisé + AO raytracé (Poupou DJ)
│   ├── PopHelmet3D.bin              # Maillage H3D3 optimisé + AO raytracé (Pop Framboise)
│   ├── Studio.hdr                   # Environnement studio Cycles 2K IBL
│   ├── AppIcon.icns                 # Icône macOS 1024px Metal
│   └── Info.plist
├── build.sh                         # Compilation Swift + signature locale/ad-hoc
├── package_dmg.sh                   # Création de HelmetWallpaper.dmg
├── deploy_remote.sh                 # Déploiement SSH + synchronisation réglages
└── export_*_3d_asset.py             # Scripts Blender d'export H3D3 & baking HDR
```

---

## Licence

Distribué sous licence [MIT](LICENSE).
