"""Initialize OpenChamber without overwriting a user's existing configuration."""

import json
import os
from pathlib import Path
import secrets
import stat
import sys
import tempfile


def create_if_missing(path, content):
    """Publish a complete private file, never replacing an existing path."""
    fd, temporary = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as file:
            file.write(content)
        try:
            os.link(temporary, path)
        except FileExistsError:
            pass
    finally:
        os.unlink(temporary)


def require_regular_file(path):
    info = path.lstat()
    if not stat.S_ISREG(info.st_mode):
        raise ValueError(f"{path} must be a regular file, not a symlink")
    return info


def prepare(directory):
    directory = Path(directory)
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)

    settings = directory / "settings.json"
    create_if_missing(settings, '{"useGlobalOpenCodeService":true}\n')
    require_regular_file(settings)
    try:
        data = json.loads(settings.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise ValueError(f"Cannot read OpenChamber settings at {settings}") from error
    if not isinstance(data, dict) or data.get("useGlobalOpenCodeService") is not True:
        raise ValueError(f"Enable the shared OpenCode service in {settings} before starting OpenChamber")

    password = directory / "ui-password"
    create_if_missing(password, secrets.token_urlsafe(32) + "\n")
    info = require_regular_file(password)
    if stat.S_IMODE(info.st_mode) & 0o077:
        raise ValueError(f"Fix permissions on {password}: it must not be accessible by group or others")
    if not password.read_text(encoding="utf-8").strip():
        raise ValueError(f"{password} must not be empty")


if __name__ == "__main__":
    try:
        prepare(Path(sys.argv[1]))
    except (OSError, ValueError) as error:
        print(f"OpenChamber setup: {error}", file=sys.stderr)
        sys.exit(1)
