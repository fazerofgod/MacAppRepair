# App Repair — packaging

## Construire
```bash
bash Packaging/build_app.sh            # produit build/App Repair.app
bash Packaging/build_app.sh --install  # + copie dans ~/Applications, enregistre l'app et les Services Finder
bash Packaging/build_app.sh --dmg      # + build/AppRepair.dmg
bash Packaging/build_app.sh --native   # arch de la machine seulement (build rapide)
```
Par défaut le binaire est **universel** (arm64 + x86_64, macOS 14+) : un `swift build --triple` par arch
(scratch dédié dans `build/.scratch-<arch>`), puis `lipo -create`. `--arch` multiple est inutilisable
sans Xcode (XCBuild). Les archs sont affichées à l'étape « Dépendances ».
Seuls les Command Line Tools sont requis. L'icône est générée par `make_icon.swift`.
Le CLI `apprepair` est embarqué dans `App Repair.app/Contents/Resources/bin/`.

## Identité de signature stable « AppRepair Local » (recommandé)
Sans certificat, la signature est ad-hoc : macOS (TCC) considère chaque rebuild comme une nouvelle app et
les autorisations (Gestion des apps, notifications) sont à réaccorder. Une identité auto-signée fixe
garde la même « exigence désignée » entre rebuilds, donc les permissions persistent.
```bash
bash Packaging/create_signing_identity.sh           # crée l'identité dans le trousseau login
bash Packaging/create_signing_identity.sh --remove  # la supprime
```
macOS demande votre mot de passe pour approuver le certificat (signature de code), et peut demander
« Toujours autoriser » au premier `codesign`. Variables : `KEYCHAIN` (trousseau cible),
`SKIP_TRUST=1` (saute l'approbation ; l'identité n'est alors pas « valide »). Le script est idempotent.
Relancez ensuite `build_app.sh` : l'identité est détectée ; réaccordez les permissions une dernière fois.

## « Operation not permitted » sur une app de /Applications
Réglages Système › Confidentialité et sécurité › **Gestion des apps** › activer « App Repair »
(bouton +, ou apparaît après un premier échec), puis relancer l'app.
