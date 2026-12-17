#!/bin/bash
# Launches the real app on throwaway data and opens every screen, inspector on and off. Fails if it crashes.
# A window will appear for a couple of minutes. Settings are overridden per run and not saved.
cd "$(dirname "$0")/.."
xcodebuild -project AgentMac.xcodeproj -scheme AgentMac -derivedDataPath .build/dd -skipMacroValidation -skipPackagePluginValidation build > .build/build.log 2>&1 || { grep -E "error:" .build/build.log; exit 1; }
BIN="$PWD/.build/dd/Build/Products/Debug/AgentMac.app/Contents/MacOS/AgentMac"
IMG="$PWD/.build/smoke/screen.png"
status=0
for inspector in YES NO; do
  rm -rf .build/smoke; mkdir -p .build/smoke/data
  cp Resources/Assets.xcassets/AppIcon.appiconset/$(ls Resources/Assets.xcassets/AppIcon.appiconset | grep png | tail -1) "$IMG"
  mkdir -p .build/smoke/files; swift Scripts/make_demo_files.swift "$PWD/.build/smoke/files" > /dev/null
  echo "--- inspector $inspector"
  AGENTMAC_SMOKE=1 AGENTMAC_SMOKE_FILES="$PWD/.build/smoke/files" AGENTMAC_SMOKE_IMAGE="$IMG" AGENTMAC_DATA_DIR="$PWD/.build/smoke/data" \
    "$BIN" -general.onboarded YES -general.inspector $inspector -general.defaultSection home -ApplePersistenceIgnoreState YES > .build/smoke/out.log 2>&1 &
  pid=$!
  ( sleep 240; kill $pid 2>/dev/null ) & dog=$!
  wait $pid; rc=$?
  kill $dog 2>/dev/null
  grep -E "^SMOKE" .build/smoke/out.log
  if [ $rc -ne 0 ]; then echo "FAILED (exit $rc)"; status=1; fi
done
exit $status
