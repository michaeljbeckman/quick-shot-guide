#!/bin/zsh
# Walks the real capture loop with nobody at the keyboard and times every hitch on the main thread.
#   Tools/stress.sh                 eight steps at this display's own size
#   Tools/stress.sh --scale 2       screenshots at Retina size (what a MacBook produces)
#   Tools/stress.sh --no-mic --no-model --autosave --cycles 12
# Needs Screen Recording. Result: SelfTestResults/stress.json; a summary is printed.
set -u
ROOT="${0:A:h:h}"
cd "$ROOT"
Tools/self-test.sh stress "$@" > /dev/null
python3 - <<'PY'
import json
r = json.load(open("SelfTestResults/stress.json"))
for k in ["pass", "reason", "scale", "microphone", "model", "worstHitchMs", "slowestCardMs", "slowestCrosshairMs",
          "doneToWindowMs", "stepsSaved", "imagesOnDisk", "captionsCleaned", "blursSaved", "title"]:
    if r.get(k) is not None: print(f"{k}: {r[k]}")
for k, v in sorted(r.get("hitches", {}).items()):
    print(f"  {k}: worst {v['worstMs']:.0f} ms, {v['over50ms']:.0f} over 50 ms, {v['over100ms']:.0f} over 100 ms, {v['lostMs']:.0f} ms lost")
for s in r.get("steps", []):
    print(f"  step {s['step']} {s['points']}: card {s['releaseToCardMs']} ms, crosshair back {s['returnToCrosshairMs']} ms, dictation {s['dictation']}")
PY
