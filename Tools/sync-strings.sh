#!/bin/zsh
# Refreshes the String Catalog from the last build (xcodebuild extracts strings but only the Xcode editor writes them back).
set -eu
ROOT="${0:A:h:h}"; cd "$ROOT"
ARGS=(); for f in $(find build/DerivedData -name "*.stringsdata" -path "*QuickShotGuide.build*" | grep -v QuickShotGuideTests); do ARGS+=(--stringsdata "$f"); done
xcrun xcstringstool sync QuickShotGuide/Resources/Localizable.xcstrings "${ARGS[@]}"
