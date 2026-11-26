# 🏁 OBD Track

App iPhone (iOS 17+) : lecture OBD2, dashboard moteur, chrono GPS pour les track days.

## Ce que fait l'app

| Onglet | Contenu |
|---|---|
| 🔧 Moteur | Compte-tours, shift light, vitesse et tuiles personnalisables (icône ⚙︎ ou tuile « + ») parmi ~38 valeurs OBD |
| 🏁 Piste | Temps au tour, delta, dernier / meilleur, régime, vitesse et valeurs moteur choisies, sur un seul écran |
| ⏱️ Chrono | Pose de la ligne, chrono détaillé, liste des tours, carte satellite avec trace |
| 📂 Sessions | Trace colorée par vitesse, courbes pédale / papillon, télémétrie de chaque canal, export CSV |
| ⚙️ Réglages | Adaptateur (Bluetooth LE, WiFi, Démo), protocole et vitesse de lecture, codes défaut, zone rouge, GPS démo |

Vitesse de lecture : en CAN, l'app interroge directement le calculateur moteur et groupe jusqu'à 6 valeurs par requête. Régime, vitesse, papillon et pédale sont lus à chaque cycle ; les autres valeurs affichées à tour de rôle. Moins de tuiles = lecture plus rapide.

Seuls les capteurs que le calculateur annonce comme supportés s'affichent.

## Matériel

- Un adaptateur **ELM327 Bluetooth LE (4.0)** ou **WiFi**.
- Les adaptateurs Bluetooth "classique" (ceux avec un code PIN 1234) **ne marchent pas sur iPhone** : Apple bloque ce type de Bluetooth.

## Compiler sans Mac (depuis ton PC Windows)

Apple impose un Mac pour compiler. On utilise un Mac dans le cloud, gratuit : GitHub Actions.

### 1. Mettre le code sur GitHub

1. Crée un dépôt vide sur github.com, nommé `obdtrack` (en **public**, les minutes macOS y sont gratuites).
2. Ouvre PowerShell dans le dossier `OBDTrack` décompressé, puis :

```powershell
git init
git add .
git commit -m "OBD Track v1"
git branch -M main
git remote add origin https://github.com/TON-PSEUDO/obdtrack.git
git push -u origin main
```

### 2. Récupérer l'application (.ipa)

1. Sur GitHub, onglet **Actions** : le build "Build IPA" démarre tout seul (8 à 12 min).
2. Coche verte ✅ : clique dessus, puis en bas télécharge **OBDTrack-ipa**.
3. Décompresse : tu obtiens `OBDTrack.ipa`.

Croix rouge ❌ : ouvre l'étape en rouge, copie le message d'erreur et envoie-le moi.

### 3. Installer sur l'iPhone avec Sideloadly (Windows)

1. Installe **Sideloadly** (sideloadly.io) et suis ses instructions (iTunes et iCloud nécessaires).
2. Branche l'iPhone en USB, glisse `OBDTrack.ipa` dans Sideloadly, entre ton identifiant Apple, clique **Start**.
3. Sur l'iPhone : Réglages > Confidentialité et sécurité > **Mode développeur** > activer, puis redémarrer.
4. Réglages > Général > **VPN et gestion de l'appareil** > faire confiance à ton identifiant Apple.

Avec un identifiant Apple gratuit, l'app expire au bout de **7 jours** : relance Sideloadly pour la réinstaller (tes sessions restent).

### Option : avec un Mac

```bash
brew install xcodegen
xcodegen generate
open OBDTrack.xcodeproj
```

Puis choisis ton iPhone et clique ▶️.

## Utilisation

1. **Tester à la maison** : Réglages > Type **Démo** > Connecter, et active **GPS démo**. Onglet Chrono : "Ligne ici", puis "Départ". Les tours tombent toutes les 50 s environ.
2. **En voiture (Bluetooth)** : contact mis, Réglages > Bluetooth > Rechercher > touche ton adaptateur > Connecter.
3. **En voiture (WiFi)** : connecte l'iPhone au WiFi de l'adaptateur, puis Réglages > WiFi > Connecter (192.168.0.10:35000 par défaut).
4. **Sur circuit** : appuie sur "Ligne ici" en passant sur la ligne de départ (ou arrêté dessus, puis roule 15 m). Appuie sur "Départ". Le chrono démarre au premier passage.
5. **Après la session** : "Stop" > enregistrer. Onglet Sessions > Exporter CSV pour l'analyse.

## Limites à connaître

- Le GPS de l'iPhone rafraîchit environ 1 fois par seconde. Le passage de ligne est interpolé entre deux points, la précision reste autour de ±0,1 à 0,2 s. Pour mieux, il faudra un GPS externe 10 Hz.
- Le débit OBD2 dépend de l'adaptateur et de la voiture : 5 à 20 requêtes/s en général.
- L'effacement des codes défaut remet aussi à zéro les tests de diagnostic (readiness) : évite juste avant un contrôle technique.

## Structure du code

```
OBDTrack/
├── App/        Point d'entrée, onglets
├── OBD/        PID.swift (formules), ELMTransport (WiFi + démo), BLETransport, OBDManager
├── GPS/        LocationManager, LapTimer (détection de ligne + delta), Geo (calculs)
├── Data/       Sessions (JSON), export CSV, formats
└── Views/      Dashboard, Chrono, Sessions, Réglages, composants (jauge, shift light)
project.yml     Description du projet pour XcodeGen
.github/        Build automatique de l'.ipa
```
