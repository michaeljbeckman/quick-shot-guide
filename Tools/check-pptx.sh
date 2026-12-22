#!/bin/zsh
# Exports the fixture guide in every style, then reads every .pptx back with
# python-pptx in a local virtual environment (Tools/.venv, gitignored, never shipped).
# Usage: Tools/check-pptx.sh            (writes to build/samples)
set -euo pipefail
ROOT="${0:A:h:h}"
OUT="$ROOT/build/samples"
mkdir -p "$OUT"
( cd "$ROOT/Packages/QuickShotGuideKit" && QUICKSHOTGUIDE_SAMPLE_DIR="$OUT" swift test --filter SampleExportTests >/dev/null )
if [[ ! -x "$ROOT/Tools/.venv/bin/python" ]]; then
  python3 -m venv "$ROOT/Tools/.venv"
  "$ROOT/Tools/.venv/bin/pip" install --quiet python-pptx
fi
"$ROOT/Tools/.venv/bin/python" - "$OUT" <<'PY'
import sys, glob, os
from pptx import Presentation
from pptx.util import Emu
failures = 0
for path in sorted(glob.glob(os.path.join(sys.argv[1], "*.pptx"))):
    try:
        p = Presentation(path)
        slides = list(p.slides)
        texts = [sh.text_frame.text for s in slides for sh in s.shapes if sh.has_text_frame]
        pics = sum(1 for s in slides for sh in s.shapes if sh.shape_type == 13)
        assert p.slide_width == Emu(12192000) and p.slide_height == Emu(6858000), "slide size"
        assert len(slides) >= 2, "slide count"
        assert pics >= len(slides) - 1, "pictures"
        # Round trip: save a copy and read it again.
        copy = path + ".roundtrip.pptx"
        p.save(copy)
        assert len(list(Presentation(copy).slides)) == len(slides)
        os.remove(copy)
        print(f"ok   {os.path.basename(path)}: {len(slides)} slides, {pics} pictures, {len(texts)} text boxes")
    except Exception as e:
        failures += 1
        print(f"FAIL {os.path.basename(path)}: {e}")
sys.exit(1 if failures else 0)
PY
