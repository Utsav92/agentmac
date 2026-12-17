#!/bin/bash
# Demo mode: builds AgentMac and launches it with an isolated data directory and synthetic files.
# Your real AgentMac data is not read or modified. Re-running recreates the sample files.
set -e
cd "$(dirname "$0")/.."
DEMO="$PWD/.build/demo"
rm -rf "$DEMO"; mkdir -p "$DEMO/data" "$DEMO/files"
swift Scripts/make_demo_files.swift "$DEMO/files"
xcodebuild -project AgentMac.xcodeproj -scheme AgentMac -derivedDataPath .build/dd -skipMacroValidation -skipPackagePluginValidation build -quiet 2>/dev/null
AGENTMAC_DATA_DIR="$DEMO/data" nohup "$PWD/.build/dd/Build/Products/Debug/AgentMac.app/Contents/MacOS/AgentMac" > "$DEMO/app.log" 2>&1 &
echo "AgentMac demo running (pid $!). Sample files: $DEMO/files"
