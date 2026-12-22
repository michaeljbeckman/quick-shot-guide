#!/bin/zsh
# Builds (and optionally tests) the app from the command line.
#   Tools/build.sh          build Debug into build/DerivedData
#   Tools/build.sh test     build and run the app's unit tests
#   Tools/build.sh clean    clean build (used for the no-warnings check)
# Output goes to build/build.log; the last line is "EXIT <code>".
set -u
ROOT="${0:A:h:h}"
cd "$ROOT"
mkdir -p build
[[ -f Local.xcconfig ]] || Tools/make-local-xcconfig.sh
command -v xcodegen >/dev/null && xcodegen generate --quiet
ACTION=(build)
case "${1:-build}" in
  test) ACTION=(build test) ;;
  clean) ACTION=(clean build) ;;
esac
xcodebuild -project QuickShotGuide.xcodeproj -scheme QuickShotGuide -destination 'platform=macOS' \
  -derivedDataPath build/DerivedData "${ACTION[@]}" > build/build.log 2>&1
CODE=$?
echo "EXIT $CODE" >> build/build.log
grep -E "error:|warning:" build/build.log | grep -v "^ " | sort -u
tail -1 build/build.log
exit $CODE
