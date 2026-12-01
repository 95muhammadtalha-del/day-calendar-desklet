#!/usr/bin/env python3
"""Rebuild setup-day-calendar.sh from the files in gcal-day@desklet/.

Usage: python build.py            (keeps version)
       python build.py 1.2        (sets a new version)
Then commit + push; installed desklets auto-update within a few hours.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).parent
SCRIPT = ROOT / "setup-day-calendar.sh"
SRC = ROOT / "gcal-day@desklet"
FILES = ["metadata.json", "settings-schema.json", "stylesheet.css", "desklet.js", "eds_events.py"]

version = sys.argv[1] if len(sys.argv) > 1 else (ROOT / "VERSION").read_text().strip()
(ROOT / "VERSION").write_text(version + "\n", newline="\n")

s = SCRIPT.read_text(encoding="utf-8")
head = s[: s.index('cat > "$D/metadata.json"')]
tail = s[s.index('chmod +x "$D/eds_events.py"'):]
head = re.sub(r'^VERSION=".*"$', f'VERSION="{version}"', head, flags=re.M)

body = ""
for f in FILES:
    tag = "__EOF_" + re.sub(r"[.\-]", "_", f) + "__"
    text = (SRC / f).read_text(encoding="utf-8").replace("\r", "")
    if not text.endswith("\n"):
        text += "\n"
    body += f"cat > \"$D/{f}\" <<'{tag}'\n{text}{tag}\n\n"

SCRIPT.write_text(head + body + tail, encoding="utf-8", newline="\n")
print(f"Built {SCRIPT.name} v{version}")
