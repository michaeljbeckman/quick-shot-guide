#!/bin/zsh
# Runs one of the app's self-tests through `open`, so macOS treats Quick Shot Guide itself
# (not Terminal) as the app asking for permissions.
#   Tools/self-test.sh capture      needs Screen Recording (macOS asks the first time)
#   Tools/self-test.sh dictation    synthesised speech through the on-device recogniser
#   Tools/self-test.sh dictation --live   10 s from the microphone (say the sentence it prints)
#   Tools/self-test.sh cleanup      the 20 fixture captions; also writes SelfTestResults/caption-test.md
#   Tools/self-test.sh export       fixture guide to PDF and PowerPoint
# Add --no-prompt to only check, never ask for a permission.
# Results: SelfTestResults/<test>.json (gitignored).
set -u
ROOT="${0:A:h:h}"
cd "$ROOT"
TEST="${1:?usage: Tools/self-test.sh capture|dictation|cleanup|export|sample|snapshots|stress [--no-prompt] [--live]}"
shift
APP="${QUICKSHOTGUIDE_APP:-build/DerivedData/Build/Products/Debug/QuickShotGuide.app}"
[[ -d "$APP" ]] || { echo "Build first: Tools/build.sh"; exit 2; }
mkdir -p SelfTestResults
OUT="$ROOT/SelfTestResults/$TEST.json"
ERR="$ROOT/SelfTestResults/$TEST.err"
rm -f "$OUT" "$ERR"
open -W -n "$APP" --stdout "$OUT" --stderr "$ERR" --args --self-test "$TEST" "$@"
cat "$OUT"
if [[ "$TEST" == "cleanup" && -s "$OUT" ]]; then
  python3 - "$OUT" "$ROOT/SelfTestResults/caption-test.md" <<'PY'
import json, sys, datetime
r = json.load(open(sys.argv[1]))
rows = r.get("rows", [])
lines = [
  "# Caption test",
  "",
  f"Generated {datetime.date.today():%b %-d, %Y} by `Tools/self-test.sh cleanup` from `Fixtures/spoken-captions.json`, inside the sandboxed app.",
  f"Apple Intelligence: {r.get('appleIntelligence')}. From the model: {r.get('fromModel')} of 20; from the rules fallback: {r.get('fromRules')}. Time: {r.get('ms', 0)/1000:.1f} s.",
  "",
  "For each row, put `ok` in the last column if the short caption needs no edit, or write what you'd change. Aim for 16 or more.",
  "",
  "| # | Screen | What was said | Short caption | Full caption | Source | Needs no edit? |",
  "|---|---|---|---|---|---|---|",
]
esc = lambda s: str(s).replace("|", "\\|")
for x in rows:
  lines.append(f"| {x['id']} | {esc(x['screen'])} | {esc(x['spoken'])} | {esc(x['short'])} | {esc(x['full'])} | {x['source']} |  |")
lines += ["", "Count of `ok`: ", ""]
open(sys.argv[2], "w").write("\n".join(lines))
print(f"wrote {sys.argv[2]}")
PY
fi
python3 -c "import json,sys; sys.exit(0 if json.load(open('$OUT')).get('pass') else 1)" 2>/dev/null
