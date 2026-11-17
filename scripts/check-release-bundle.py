#!/usr/bin/env python3
"""Check the assembled desktop bundle before it is added to an installer."""

from pathlib import Path
import sys


def check_bundle(root: Path) -> None:
    if not root.is_dir():
        raise SystemExit("The release bundle is missing.")

    private_names = {
        ".aws", ".dart_tool", ".env", ".git", ".ssh", ".verification",
        "cookies", "credentials.json", "keychain", "login data", "user data",
    }
    private_suffixes = (
        ".db", ".sqlite", ".sqlite3", "-journal", "-shm", "-wal",
        ".keychain-db", ".p12", ".pfx", ".pem", ".mobileprovision",
        ".tangerine-backup.json",
    )
    for path in root.rglob("*"):
        name = path.name.lower()
        if (
            name in private_names
            or name.startswith((".env.", "tangerine-backup-"))
            or name.endswith(private_suffixes)
        ):
            raise SystemExit(f"Unexpected application data in bundle: {path.relative_to(root)}")
        if path.is_symlink() and not path.resolve().is_relative_to(root):
            raise SystemExit(f"Bundle link points outside the bundle: {path.relative_to(root)}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: check-release-bundle.py BUNDLE_DIRECTORY")
    check_bundle(Path(sys.argv[1]).resolve())
