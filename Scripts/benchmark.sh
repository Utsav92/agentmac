#!/bin/bash
# Measures inference, OCR, retrieval and workflow numbers on this Mac -> Benchmarks/results.md
cd "$(dirname "$0")/.."
TEST_RUNNER_AGENTMAC_BENCH=1 xcodebuild -project AgentMac.xcodeproj -scheme AgentMac -derivedDataPath .build/dd -skipMacroValidation -skipPackagePluginValidation -parallel-testing-enabled NO -only-testing:AgentMacTests/BenchmarkTests test > .build/bench.log 2>&1
grep -E "error:|✘|recorded an issue|\*\* TEST" .build/bench.log | cut -c1-400
cat Benchmarks/results.md 2>/dev/null
