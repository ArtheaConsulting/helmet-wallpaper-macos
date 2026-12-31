# Helmet Wallpaper 3D — macOS Live Metal Wallpaper

Fond d'écran animé **3D natif SceneKit + Metal** pour macOS (Apple Silicon), réactif en temps réel à la musique système (CoreAudio Process Tap, zéro driver virtuel), au mouvement du curseur et au multi-écrans ProMotion / Ultrawide.

<p align="center">
  <img src="docs/screenshots/dj.png" width="32%" alt="Casque DJ V.IA" />
  <img src="docs/screenshots/poupou.png" width="32%" alt="Poupou DJ Glacier" />
  <img src="docs/screenshots/pop.png" width="32%" alt="Pop Framboise" />
</p>
<p align="center">
  <img src="docs/screenshots/drop_the_bass.png" width="48%" alt="DROP THE BASS sur drop majeur" />
</p>

---

## Fonctionnalités principales

### 4 personnages 3D PBR haute finition
- **Casque DJ (V.IA)** : coque obsidienne laquée, biseaux titane/carbone, visière double couche (matrice LED encastrée + verre fumé Fresnel réfléchissant les LEDs), anneaux d'oreilles lumineux.
- **Casque Chanteuse (V.IA)** : visière panoramique, yeux LED rosés, chouchou rose et queue de cheval 3D animée par physique ressort/pendule GPU.
- **Poupou DJ & Pop (Sugar Pop Run)** : **10 saveurs officielles** (*Glacier, Framboise, Bleu électrique, Bubble-gum, Cerise, Menthe, Citron, Mandarine, Violette, Grenadine*) avec transition fluide en temps réel sur GPU.

### Audio temps réel & Equalizer haute précision
- **Capture audio système native macOS 14.2+** via CoreAudio Process Tap (aucun driver BlackHole/Loopback nécessaire) ou micro.
- **FFT 2048 points (`vDSP`) sur 64 bandes logarithmiques** (`35 Hz → 16 kHz`) avec compensation de pente spectrale pour distinguer nettement basses, voix, synthés et cymbales.
- **Ondes de choc 3D sur les oreilles** déclenchées exclusivement sur les vraies sub-basses (`36–95 Hz` avec rejet des caisses claires et voix), texture réglable de *Net / Laser* à *Diffus / Voluptueux*.
- **Détection des drops majeurs** indépendante du volume : affiche en rythme avec les kicks la séquence LED **`DROP` → `THE` → `BASS`** (désactivable en 1 clic dans la barre des menus ou les réglages) ainsi que des réactions `♥` / `> <`.

### Multi-écrans, ProMotion & Ultra-basse consommation
- **1 personnage, 1 saveur et 1 style d'equalizer distincts par écran** + **Mode Duo complice** (les personnages sur deux écrans se jettent des regards et des clins d'œil).
- **Support ProMotion 120 Hz, 180 Hz & Ultrawide 21:9 / 32:9** : `CADisplayLink` matériel par dalle calé sur `30` ou `60 fps` VSync (diviseurs exacts sans saccade) + halo d'arrière-plan studio plein écran configurable.
- **Conçu pour tourner toute la journée sans y penser** :
  - **Auto-pause intelligent (`0,0 %` GPU)** par zone du casque dès qu'une fenêtre recouvre le personnage.
  - **Repos 100 % événementiel (`0,0 %` GPU, zéro polling 10 Hz)** entre les animations, réveil instantané sur mouvement souris, signal audio ou clignement autonome.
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
│   ├── AudioCaptureEngine.swift     # CoreAudio Process Tap, FFT vDSP, détecteur kicks & drops majeurs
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
