#!/usr/bin/env bash
# Takes the pictures of the app in one language and makes them small enough to keep.
#
#   scripts/ci/language-pictures.sh <language>
#
# The pictures are in build/shots/<language>, with cut.txt, the list of texts that end with an ellipsis.
# Fails when a page could not be shown or something on it overflowed, and says so in the summary of the job.
set -euo pipefail

language=${1:?usage: language-pictures.sh <language>}
folder=build/shots/$language
events=build/shots/$language.json
rm -rf "$folder"
mkdir -p "$folder"

# iOS in light, Android in dark and Android with text at 200 %, and the few pictures without a look.
looks='(glass_light|material_dark|material_light_200)$|menus and filters$|the strip says'

status=0
FC_LANGUAGE=$language flutter test --no-pub -r failures-only --file-reporter "json:$events" --name "$looks" \
  test/pictures.dart || status=$?

python3 - "$language" "$events" >> "${GITHUB_STEP_SUMMARY:-/dev/stdout}" <<'PYTHON'
import json, re, sys

language, path = sys.argv[1:]
tests, wrong = {}, {}
for line in open(path, encoding="utf-8"):
    event = json.loads(line)
    if not isinstance(event, dict):
        continue
    match event.get("type"):
        case "testStart":
            tests[event["test"]["id"]] = event["test"]
        case "print":
            wrong.setdefault(event["testID"], []).append(event["message"])
        case "error":
            wrong.setdefault(event["testID"], []).append(event["error"])
        case "testDone" if event["result"] != "success":
            test = tests[event["testID"]]
            said = "\n".join(wrong.get(event["testID"], []))
            what = re.findall(r"overflowed by [\d.]+ pixels on the \w+|file://\S+?/(?:lib|packages)/\S+\.dart:\d+", said)
            rest = [line for line in said.splitlines() if line.strip() and not line.startswith("═")]
            reason = ", ".join(dict.fromkeys(what)) or " ".join(rest[:3])[:300]
            print(f"- **{language}** · {test['name']}: {reason}")
PYTHON

# A tenth of the size, and still sharp enough to read.
find "$folder" -name '*.png' -print0 | xargs -0 -r -n 16 -P "$(nproc)" python3 -c '
import os, sys
from PIL import Image
for name in sys.argv[1:]:
    Image.open(name).convert("RGB").save(name[:-4] + ".jpg", quality=80, optimize=True)
    os.remove(name)
'
du -sh "$folder"
exit "$status"
