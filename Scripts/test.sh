#!/bin/bash
# Runs unit + integration tests. Output: summary on stdout, full log in .build/test.log
cd "$(dirname "$0")/.."
mkdir -p .build
xcodebuild -project AgentMac.xcodeproj -scheme AgentMac -derivedDataPath .build/dd -skipMacroValidation -skipPackagePluginValidation -parallel-testing-enabled NO test "$@" > .build/test.log 2>&1
grep -E "AgentMac.*error:|✘|recorded an issue|Test run with|\*\* TEST|➜ Test .* skipped" .build/test.log | cut -c1-500 | head -60
