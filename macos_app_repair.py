#!/usr/bin/env python3
"""
Script macOS pour corriger l'erreur "damaged app cannot be opened".

Fonctionnalités :
- Intégration Finder (Clic droit -> Action rapide / Service)
- Traitement par lot (sélection multiple ou éléments sélectionnés dans Finder)
- Nettoyage complet des attributs étendus (quarantaine + detritus / resource forks)
- Signature ad-hoc uniquement pour le code (bundles, Mach-O), et seulement si la signature n'est pas déjà valide
- Popups explicites de résultat (forcées au premier plan via Finder)
- Support de l'élévation de privilèges administrateur (si permissions insuffisantes)
"""

from __future__ import annotations

import argparse
import logging
import logging.handlers
import os
import shlex
import shutil
import subprocess
import sys
from pathlib import Path

USER_HOME = Path.home()
PROJECT_DIR = Path(__file__).resolve().parent
LOG_FILE_PATH = USER_HOME / "Library" / "Logs" / "macos_app_repair" / "app.log"

DEFAULT_SELECT_DIR = USER_HOME / "Documents" / "Perso" / "scripts"

BUNDLE_SUFFIXES = {".app", ".framework", ".bundle", ".plugin", ".appex", ".kext"}
MACHO_MAGICS = {
    bytes.fromhex(h)
    for h in ("feedface", "feedfacf", "cefaedfe", "cffaedfe", "cafebabe", "bebafeca")
}
READONLY_MESSAGE = (
    "Élément sur un volume en lecture seule (image disque montée) : "
    "traitez le .dmg d'origine ou copiez l'app avant de la réparer."
)


def setup_logging() -> Path:
    LOG_FILE_PATH.parent.mkdir(parents=True, exist_ok=True)

    logger = logging.getLogger()
    logger.setLevel(logging.INFO)

    for handler in list(logger.handlers):
        logger.removeHandler(handler)

    file_handler = logging.handlers.RotatingFileHandler(
        LOG_FILE_PATH, maxBytes=1_000_000, backupCount=3, encoding="utf-8"
    )
    file_handler.setFormatter(
        logging.Formatter("%(asctime)s | %(levelname)s | %(name)s | %(message)s")
    )

    console_handler = logging.StreamHandler(sys.stdout)
    console_handler.setFormatter(logging.Formatter("%(levelname)s: %(message)s"))

    logger.addHandler(file_handler)
    logger.addHandler(console_handler)

    logging.info("Fichier de log utilisé: %s", LOG_FILE_PATH)
    return LOG_FILE_PATH


def run_command(command: list[str], check: bool = True) -> subprocess.CompletedProcess[str]:
    logging.info("Exécution: %s", " ".join(command))
    result = subprocess.run(command, text=True, capture_output=True, check=False)

    if result.stdout.strip():
        logging.info("stdout: %s", result.stdout.strip())
    if result.stderr.strip():
        logging.warning("stderr: %s", result.stderr.strip())

    if check and result.returncode != 0:
        raise RuntimeError(
            f"Commande échouée ({result.returncode}): {' '.join(command)}\n{result.stderr.strip()}"
        )

    return result


def run_osascript(script: str, check: bool = True) -> subprocess.CompletedProcess[str]:
    return run_command(["osascript", "-e", script], check=check)


def applescript_escape(value: str) -> str:
    return value.replace("\\", "\\\\").replace('"', '\\"')


def dialogs_disabled() -> bool:
    return bool(os.environ.get("MACOS_APP_REPAIR_NO_DIALOG"))


def show_info_dialog(title: str, message: str) -> None:
    if dialogs_disabled():
        print(f"[DIALOG] {title}\n{message}")
        return
    safe_title = applescript_escape(title)
    safe_msg = applescript_escape(message)
    script = f'''
tell application "Finder"
    activate
    display dialog "{safe_msg}" buttons {{"OK"}} default button "OK" with icon note with title "{safe_title}"
end tell
'''
    try:
        run_osascript(script, check=False)
    except Exception as exc:
        logging.warning("Impossible d'afficher la fenêtre d'information: %s", exc)


def show_error_dialog(message: str) -> None:
    if dialogs_disabled():
        print(f"[DIALOG-ERREUR]\n{message}")
        return
    safe_msg = applescript_escape(message)
    script = f'''
tell application "Finder"
    activate
    display dialog "{safe_msg}" buttons {{"OK"}} default button "OK" with icon stop with title "macos_app_repair ❌"
end tell
'''
    try:
        run_osascript(script, check=False)
    except Exception as exc:
        logging.warning("Impossible d'afficher la fenêtre d'erreur: %s", exc)


def choose_files_with_dialog(default_dir: Path) -> list[Path]:
    target_dir = default_dir if default_dir.exists() else USER_HOME
    script = f'''
tell application "Finder"
    activate
    set defaultFolder to POSIX file "{target_dir.as_posix()}"
    set selectedFiles to choose file with prompt "Sélectionne un ou plusieurs fichiers/apps à corriger" default location defaultFolder with multiple selections allowed
    set posixPaths to ""
    repeat with aFile in selectedFiles
        set posixPaths to posixPaths & (POSIX path of aFile) & linefeed
    end repeat
    return posixPaths
end tell
'''
    try:
        result = run_osascript(script, check=True)
        raw_output = result.stdout.strip()
        if not raw_output:
            logging.info("Aucun fichier sélectionné.")
            return []

        paths = [Path(line.strip()).resolve() for line in raw_output.splitlines() if line.strip()]
        return paths
    except Exception as exc:
        logging.error("Sélection annulée ou impossible: %s", exc)
        return []


def is_permission_error(stderr: str) -> bool:
    return "Permission denied" in stderr or "Operation not permitted" in stderr


def build_elevated_script(argv: list[str]) -> str:
    """Construit l'AppleScript d'élévation : échappement shell (shlex) puis AppleScript."""
    shell_command = shlex.join(argv)
    return f'do shell script "{applescript_escape(shell_command)}" with administrator privileges'


def remove_quarantine_and_detritus(target_path: Path) -> None:
    """Nettoie récursivement tous les attributs étendus (quarantaine + FinderInfo/detritus)."""
    cmd = ["xattr", "-cr", str(target_path)]
    res = subprocess.run(cmd, text=True, capture_output=True)
    if res.returncode == 0:
        logging.info("Attributs de quarantaine et métadonnées nettoyés pour: %s", target_path)
        return

    stderr = res.stderr.strip()
    if "Read-only file system" in stderr:
        raise RuntimeError(READONLY_MESSAGE)
    if is_permission_error(stderr):
        logging.warning("Permission refusée. Demande de privilèges administrateur...")
        run_osascript(build_elevated_script(cmd), check=True)
        return
    raise RuntimeError(f"Nettoyage des attributs échoué (xattr, code {res.returncode}): {stderr or 'erreur inconnue'}")


def is_code(target_path: Path) -> bool:
    """Bundle (.app, .framework...) ou fichier Mach-O (d'après les 4 premiers octets)."""
    if target_path.is_dir():
        return target_path.suffix.lower() in BUNDLE_SUFFIXES
    try:
        with target_path.open("rb") as fh:
            return fh.read(4) in MACHO_MAGICS
    except OSError as exc:
        logging.warning("Lecture impossible de %s: %s", target_path, exc)
        return False


def unsealed_contents_hint(target_path: Path, stderr: str) -> str:
    extras = sorted(e.name for e in target_path.iterdir() if e.name != "Contents") if target_path.is_dir() else []
    listing = "\n".join(f"  - {name}" for name in extras) or "  (aucune entrée détectée)"
    return (
        f"Signature impossible : « unsealed contents present in the bundle root ».\n"
        f"Le bundle contient des éléments à sa racine autres que « Contents » :\n{listing}\n"
        f"Retirez ces éléments de la racine du bundle (ou déplacez-les dans Contents/) puis relancez."
    )


def ad_hoc_codesign(target_path: Path, force: bool = False) -> str:
    """Retourne l'action effectuée : 'signed', 'kept' ou 'skipped'."""
    if not is_code(target_path):
        logging.info("%s: signature ignorée (pas du code)", target_path.name)
        return "skipped"

    if shutil.which("codesign") is None:
        raise RuntimeError("Outil 'codesign' introuvable sur le système.")

    if not force:
        verify = subprocess.run(
            ["codesign", "--verify", "--strict", str(target_path)], text=True, capture_output=True
        )
        if verify.returncode == 0:
            logging.info("%s: signature déjà valide, conservée", target_path.name)
            return "kept"

    cmd = ["codesign", "--force", "--deep", "--sign", "-", str(target_path)]
    res = subprocess.run(cmd, text=True, capture_output=True)
    if res.returncode != 0 and is_permission_error(res.stderr):
        logging.warning("Permission refusée pour codesign. Demande de privilèges administrateur...")
        run_osascript(build_elevated_script(cmd), check=True)
    elif res.returncode != 0:
        if "unsealed contents present in the bundle root" in res.stderr:
            raise RuntimeError(unsealed_contents_hint(target_path, res.stderr))
        raise RuntimeError(f"Signature échouée: {res.stderr.strip()}")
    else:
        logging.info("Signature ad-hoc appliquée à: %s", target_path)
    return "signed"


def process_items(targets: list[Path], enable_codesign: bool, log_file_path: Path, force_sign: bool = False) -> bool:
    """Traitement des cibles avec popup récapitulative explicite au premier plan sur le Finder."""
    successes: list[str] = []
    failures: list[tuple[str, str]] = []
    sign_counts = {"signed": 0, "kept": 0, "skipped": 0}

    for target_path in targets:
        if not target_path.exists():
            failures.append((target_path.name, "Fichier ou dossier introuvable"))
            continue

        try:
            remove_quarantine_and_detritus(target_path)
            if enable_codesign:
                sign_counts[ad_hoc_codesign(target_path, force=force_sign)] += 1
            successes.append(target_path.name)
        except Exception as exc:
            logging.exception("Échec sur %s: %s", target_path, exc)
            failures.append((target_path.name, str(exc)))

    # 1. Succès total
    if successes and not failures:
        if len(successes) == 1:
            msg = f"L'élément « {successes[0]} » est maintenant réparé !"
        else:
            msg = f"{len(successes)} éléments sont maintenant réparés :\n" + "\n".join(f"• {name}" for name in successes)

        msg += "\n\nTâches effectuées :\n• Quarantaine et métadonnées nettoyées"
        if enable_codesign:
            if sign_counts["signed"]:
                msg += f"\n• Signature ad-hoc appliquée ({sign_counts['signed']})"
            if sign_counts["kept"]:
                msg += f"\n• Signature déjà valide, conservée ({sign_counts['kept']})"
            if sign_counts["skipped"]:
                msg += f"\n• Signature ignorée, pas du code ({sign_counts['skipped']})"
        msg += f"\n\nLogs : {log_file_path}"

        show_info_dialog("macos_app_repair ✅", msg)
        return True

    # 2. Succès partiel
    elif successes and failures:
        msg = f"Traitement partiellement terminé ({len(successes)} réussi(s), {len(failures)} échec(s)).\n\n"
        msg += "Réparés :\n" + "\n".join(f"• {name}" for name in successes) + "\n\n"
        msg += "Échecs :\n" + "\n".join(f"• {name} : {reason}" for name, reason in failures)

        show_error_dialog(msg)
        return False

    # 3. Échec total
    else:
        msg = "La réparation a échoué.\n\nRaison(s) du problème :\n"
        msg += "\n".join(f"• {name} : {reason}" for name, reason in failures)
        msg += f"\n\nConsulte les logs pour plus de détails : {log_file_path}"

        show_error_dialog(msg)
        return False


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Répare un ou plusieurs fichiers/apps macOS.")
    parser.add_argument(
        "files",
        nargs="*",
        type=Path,
        help="Fichiers/Applications passés depuis le Finder ou le terminal",
    )
    parser.set_defaults(codesign=True)
    parser.add_argument(
        "--no-codesign",
        action="store_false",
        dest="codesign",
        help="Désactive la signature ad-hoc.",
    )
    parser.add_argument(
        "--force-sign",
        action="store_true",
        help="Re-signe même si la signature existante est déjà valide.",
    )
    parser.add_argument(
        "--source-dir",
        type=Path,
        default=DEFAULT_SELECT_DIR,
        help=f"Dossier de sélection par défaut (défaut: {DEFAULT_SELECT_DIR})",
    )
    return parser.parse_args()


def main() -> int:
    log_file_path = setup_logging()
    logging.info("Démarrage du script macos_app_repair.")

    if sys.platform != "darwin":
        logging.error("Ce script est conçu uniquement pour macOS.")
        return 1

    args = parse_args()

    # Appel direct avec des arguments (ex: via Quick Action Finder)
    if args.files:
        logging.info("Exécution avec arguments: %s", args.files)
        success = process_items(args.files, args.codesign, log_file_path, args.force_sign)
        return 0 if success else 1

    # Mode interactif avec sélecteur de fichiers si aucun argument n'est transmis
    selected_paths = choose_files_with_dialog(args.source_dir)
    if not selected_paths:
        logging.info("Opération annulée par l'utilisateur.")
        return 0

    success = process_items(selected_paths, args.codesign, log_file_path, args.force_sign)
    return 0 if success else 1


if __name__ == "__main__":
    sys.exit(main())