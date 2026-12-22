#!/bin/zsh
# Draws Quick Shot Guide's windows on the fixture guide and saves them as PNGs in build/snapshots.
# No permissions needed: the app draws its own windows.
set -u
ROOT="${0:A:h:h}"
cd "$ROOT"
Tools/self-test.sh snapshots > /dev/null
mkdir -p build/snapshots
python3 - <<'PY'
import json, base64, os
r = json.load(open("SelfTestResults/snapshots.json"))
for name, b64 in (r.get("snapshots") or {}).items():
    if b64:
        open(f"build/snapshots/{name}.png", "wb").write(base64.b64decode(b64))
        print(f"build/snapshots/{name}.png")
print("pass:", r.get("pass"), r.get("reason", ""))
PY
