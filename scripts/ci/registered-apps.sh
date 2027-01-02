#!/usr/bin/env bash
# Writes connectors.local.json from what the variables of the repository say, so that the build knows how the app is
# called at Dropbox and GitHub. Without them it writes nothing. They are no secrets: everybody finds them in the app.
# See docs/release.md.
set -euo pipefail

cd "$(dirname "$0")/../.."
python3 - << 'PYTHON'
import json, os, re, sys

names = ["DROPBOX_APP_KEY", "GITHUB_CLIENT_ID"]
ids = {name: os.environ.get(name, "").strip() for name in names}
ids = {name: value for name, value in ids.items() if value}
for name, value in ids.items():
    if not re.fullmatch(r"[A-Za-z0-9._-]+", value):
        sys.exit(f"ERROR: {name} is not an id.")
if ids:
    with open("connectors.local.json", "w") as file:
        json.dump(ids, file)
if os.environ.get("SEND") == "true":
    for name in names:
        if name not in ids:
            print(f"::warning::{name} is not set, so this app is not registered there. See docs/release.md.")
print("Registered at:", ", ".join(ids) or "no service")
PYTHON
