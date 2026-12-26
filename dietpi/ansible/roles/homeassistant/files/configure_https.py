"""Manage the Home Assistant HTTPS settings in its storage files."""

import json
import os
import shutil
import ssl
import sys
from pathlib import Path
from typing import Any
from urllib.parse import urlsplit

STORAGE = Path("/config/.storage")
HTTP_FILE = STORAGE / "http"
CORE_FILE = STORAGE / "core.config"
BACKUP = Path("/config/.https_backup")
HTTP_VERSION = 3
CORE_VERSION = 1
CORE_MINOR_VERSION = 4
EXIT_DIFFERS = 3
HTTPS_SETTINGS = {
    "ssl_certificate": "/certs/server.crt",
    "ssl_key": "/certs/server.key",
    "ssl_profile": "modern_v6",
}


def read_storage(path: Path, version: int) -> dict[str, Any]:
    """Read a storage file and reject an unknown format."""
    document = json.loads(path.read_text(encoding="utf-8"))
    if document.get("version") != version or not isinstance(document.get("data"), dict):
        sys.exit(f"{path} has an unsupported format, nothing was changed")
    return document


def load() -> tuple[dict[str, Any], dict[str, Any]]:
    """Load the HTTP and core settings."""
    if not HTTP_FILE.is_file():
        sys.exit(f"{HTTP_FILE} not found, nothing was changed")
    http = read_storage(HTTP_FILE, HTTP_VERSION)
    stable = http["data"].get("stable")
    if not isinstance(stable, dict) or "ssl_profile" not in stable or "pending" not in http["data"]:
        sys.exit(f"{HTTP_FILE} has an unsupported format, nothing was changed")
    if CORE_FILE.is_file():
        return http, read_storage(CORE_FILE, CORE_VERSION)
    core = {
        "version": CORE_VERSION,
        "minor_version": CORE_MINOR_VERSION,
        "key": "core.config",
        "data": {"radius": 100},
    }
    return http, core


def matches(http: dict[str, Any], core: dict[str, Any], url: str) -> bool:
    """Tell whether the stored settings are the wanted ones."""
    stable = http["data"]["stable"]
    pending = http["data"]["pending"]
    on_trial = pending is not None and pending.get("error") is None
    return (
        not on_trial
        and all(stable.get(key) == value for key, value in HTTPS_SETTINGS.items())
        and core["data"].get("internal_url") == url
    )


def write_storage(path: Path, document: dict[str, Any]) -> None:
    """Replace a storage file atomically."""
    temporary = path.with_name(f"{path.name}.tmp")
    temporary.write_text(json.dumps(document, indent=2, ensure_ascii=False), encoding="utf-8")
    temporary.chmod(0o600)
    os.replace(temporary, path)


def backup() -> None:
    """Copy the current storage files aside."""
    temporary = BACKUP.with_name(f"{BACKUP.name}.tmp")
    shutil.rmtree(temporary, ignore_errors=True)
    shutil.rmtree(BACKUP, ignore_errors=True)
    temporary.mkdir(mode=0o700)
    for path in (HTTP_FILE, CORE_FILE):
        if path.is_file():
            shutil.copy2(path, temporary / path.name)
    temporary.rename(BACKUP)


def check(url: str) -> None:
    """Exit with a dedicated code when the settings differ."""
    if not matches(*load(), url):
        sys.exit(EXIT_DIFFERS)


def apply(url: str) -> None:
    """Back up the storage files and write the wanted settings."""
    http, core = load()
    for key in ("ssl_certificate", "ssl_key"):
        if not Path(HTTPS_SETTINGS[key]).is_file():
            sys.exit(f"{HTTPS_SETTINGS[key]} not found, nothing was changed")
    backup()
    http["data"]["stable"].update(HTTPS_SETTINGS)
    http["data"]["pending"] = None
    core["data"]["internal_url"] = url
    write_storage(HTTP_FILE, http)
    write_storage(CORE_FILE, core)


def serves_certificate(port: int) -> bool:
    """Tell whether the running server presents the configured certificate."""
    try:
        wanted = ssl.PEM_cert_to_DER_cert(Path(HTTPS_SETTINGS["ssl_certificate"]).read_text(encoding="ascii"))
        served = ssl.PEM_cert_to_DER_cert(ssl.get_server_certificate(("127.0.0.1", port), timeout=10))
    except (OSError, ValueError):
        return False
    return served == wanted


def confirm(url: str) -> None:
    """Check the running server and the settings, then drop the backup."""
    if not serves_certificate(urlsplit(url).port or 443):
        sys.exit("Home Assistant does not serve the configured certificate")
    check(url)
    shutil.rmtree(BACKUP, ignore_errors=True)


def restore() -> None:
    """Put the backed up storage files back."""
    if not BACKUP.is_dir():
        return
    for path in (HTTP_FILE, CORE_FILE):
        saved = BACKUP / path.name
        if saved.is_file():
            shutil.copy2(saved, path)
        else:
            path.unlink(missing_ok=True)
    shutil.rmtree(BACKUP)


def main() -> None:
    """Run the requested action."""
    match sys.argv[1:]:
        case ["check", url]:
            check(url)
        case ["apply", url]:
            apply(url)
        case ["confirm", url]:
            confirm(url)
        case ["restore"]:
            restore()
        case _:
            sys.exit("usage: configure_https.py check|apply|confirm <url> | restore")


if __name__ == "__main__":
    main()
