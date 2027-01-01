"""Refuse an existing or lower stable Mac version before signing."""
import re
import sys
from pathlib import Path

version = tuple(map(int, sys.argv[1].split(".")))
for tag in Path(sys.argv[2]).read_text().splitlines():
    match = re.fullmatch(r"macos-v(\d+)\.(\d+)\.(\d+)", tag)
    if match and tuple(map(int, match.groups())) >= version:
        sys.exit(f"Version must be newer than {tag}")
