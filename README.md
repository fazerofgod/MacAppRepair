# MacAppRepair — App Repair

Réparez en un glisser-déposer les apps macOS refusées avec le message **« … est endommagé et ne peut pas être ouvert »**.

App Repair retire l'attribut de quarantaine (`com.apple.quarantine`) et re-signe l'app (signature ad-hoc) **seulement quand c'est nécessaire**, après un diagnostic : signature valide, quarantaine déjà approuvée et apps Developer ID sont laissées intactes.

> ⚠️ Ne réparez que des apps dont vous connaissez la provenance : la quarantaine et Gatekeeper sont des protections de macOS.

## Fonctionnalités

- **Réparer** : déposez des `.app`, `.dmg`, `.pkg` ou dossiers ; diagnostic immédiat (quarantaine, signature, actions prévues).
- **Vérifier** : prévisualisation sans rien modifier — *Prêt*, *Mot de passe requis*, *Bloqué* (protection « Gestion des apps », volume en lecture seule, bundle altéré) ou *Rien à faire*.
- **Scanner** les apps installées et ne montrer que celles à problème ; masquer des apps, recherche.
- **Installer depuis un `.dmg`** : montage, copie dans `/Applications` (ou `~/Applications`), réparation, éjection — l'ancienne version part à la Corbeille seulement si la copie a réussi.
- **Surveiller les téléchargements** : notification « Vérifier / Réparer / Installer » dès qu'une app en quarantaine arrive.
- **Icône dans la barre des menus** : déposez une app dessus pour la réparer sans ouvrir la fenêtre.
- **Exporter un rapport** (Markdown ou JSON) et **copier les erreurs** en un clic.
- **Élévation administrateur** à la demande, détection de la protection macOS « Gestion des apps » avec lien direct vers le bon réglage.
- **Service Finder** « Réparer avec App Repair » et ouverture de fichiers via « Ouvrir avec ».
- **CLI** `apprepair` embarquée dans l'app.

## Prérequis

- macOS 14 Sonoma ou plus récent — Apple Silicon et Intel (binaire universel).
- Pour compiler : Swift 6 (les **Command Line Tools** suffisent, Xcode n'est pas nécessaire) — `xcode-select --install`.
- Aucune dépendance externe.

## Démarrage rapide

| Fichier | Rôle |
|---|---|
| `Build_App.command` | Construit `AppRepair/build/App Repair.app` (universel, dépendances vérifiées) puis l'ouvre. |
| `App_Repair.command` | Lance l'app : `~/Applications/App Repair.app`, sinon le build, sinon la version de développement. |

```bash
bash AppRepair/Packaging/build_app.sh             # build universel
bash AppRepair/Packaging/build_app.sh --native    # build rapide (arch de la machine)
bash AppRepair/Packaging/build_app.sh --install   # + copie dans ~/Applications
bash AppRepair/Packaging/build_app.sh --dmg       # + image disque
```

### Garder les permissions macOS entre deux builds

Avec une signature ad-hoc, macOS traite chaque build comme une nouvelle app : les autorisations (Gestion des apps, notifications) sont à réaccorder. Créez une fois une identité de signature locale stable :

```bash
bash AppRepair/Packaging/create_signing_identity.sh          # crée « AppRepair Local »
bash AppRepair/Packaging/create_signing_identity.sh --remove # la supprime
```

Détails : [`AppRepair/Packaging/README.md`](AppRepair/Packaging/README.md).

## Ligne de commande

```bash
apprepair diagnose [--deep] <chemins…>
apprepair repair [--dry-run] [--full-check] [--force-sign] [--no-sign] [--force-quarantine] [--jobs N]
                 [--report md|json] [--output FICHIER] <chemins…>
apprepair install [--dest DIR] [--no-sign] [--force-sign] [--force-quarantine] [--full-check] <fichier.dmg>
apprepair scan [--report md|json] [--output FICHIER]
```

Depuis le bundle : `"App Repair.app/Contents/Resources/bin/apprepair"`. En développement : `cd AppRepair && swift run apprepair …`.

## « Operation not permitted » sur une app de /Applications

Depuis macOS 13, la protection **Gestion des apps** empêche de modifier les apps d'autres éditeurs, même en administrateur. App Repair la détecte (bouton « Vérifier ») et ouvre le réglage : **Réglages Système › Confidentialité et sécurité › Gestion des apps** › activer « App Repair ».

## Structure

```
AppRepair/                    Package Swift
├── Sources/RepairKit/        Moteur : diagnostic, quarantaine, signature, vérification, DMG, rapports
├── Sources/apprepair/        CLI
├── Sources/AppRepairGUI/     App SwiftUI
├── Tests/RepairKitTests/     Tests (Swift Testing)
└── Packaging/                build_app.sh, Info.plist, icône, identité de signature
macos_app_repair.py           Version Python d'origine (script autonome, stdlib)
```

## Développement

```bash
cd AppRepair
swift build -c release
swift test
```

Journal : `~/Library/Logs/AppRepair/` (menu *App Repair › Afficher le journal*).
