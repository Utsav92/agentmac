# Testing

| Command | Runs |
|---|---|
| `Scripts/test.sh` | Unit, safety, integration (real OCR, Foundation Models and MLX where available), acceptance scenarios |
| `TEST_RUNNER_AGENTMAC_NET=1 Scripts/test.sh` | Also downloads BGE (~135 MB) through the real downloader |
| `TEST_RUNNER_AGENTMAC_SNAPSHOTS=/out/dir Scripts/test.sh` | Also renders main screens to PNG (text on Liquid Glass renders dark offscreen; that is a capture artifact) |
| `TEST_RUNNER_AGENTMAC_WHISPER=1 Scripts/test.sh` | Also downloads Whisper Base (~150 MB) and transcribes speech synthesized with `say` |
| `TEST_RUNNER_AGENTMAC_ALL_MODELS=1 Scripts/test.sh` | Also downloads the four larger catalog models (~9 GB) and checks a real answer from each |
| `Scripts/smoke.sh` | Launches the real app on throwaway data: opens every screen at two window sizes, inspector on and off, then runs summary, screenshot, organize + undo and the palette. Run it after any UI change |
| `Scripts/benchmark.sh` | Performance measurements |
| `xcodebuild -project AgentMac.xcodeproj -scheme AgentMacUI test` | XCUITests. They take over the pointer. **Written and compiling, not yet run** |

Accessibility fixture tests (`AccessibilityFixtureTests`) drive the `AXFixture` app. Build that scheme and grant AgentMac Accessibility access to enable them. **Not yet run.**

All file tests use temporary directories. Quit any running AgentMac before running hosted tests, or the test runner cannot attach.

## Acceptance scenarios

| # | Scenario | Coverage |
|---|---|---|
| 1 | Three PDFs → cited summary → export | Automated through `AppModel`, real Foundation Model |
| 2 | Screenshot question | Automated with an image file, real OCR + model. Live capture: manual |
| 3 | Organize → approve → verify → undo | Automated, real file system (temp dir), incl. rejection |
| 4 | Push-to-talk voice | **Manual**, needs microphone grant |
| 5 | Multi-step report saved to a folder | Automated, real model, approval asserted |
| 6 | Accessibility app interaction | **Manual / gated**, needs Accessibility grant |
| 7 | Permission enforcement | Automated: out-of-scope action refused before an approval is even shown |
