# Progress

Last updated: 17 Dec 2026. Environment: macOS 27.0, Xcode 27.3, Swift 6.4, M5 Pro, 24 GB.

## Phase

Phases 1–9 implemented. Phase 10 (release) is partial: docs and benchmarks done; manual verification of permission-gated features, signing and notarization remain.

## Completed and verified by running it

- Debug and Release builds; app launches in demo mode and idles at ~0% CPU, ~190 MB
- Unit, safety, integration and acceptance tests passing (opt-in and permission-gated tests skipped by default)
- Resume of a failed task after a simulated relaunch: finished steps not repeated, approval asked again, undone tasks refused
- Image search by content: photos with neutral file names found by "zebra" and "penguin"
- Cited multi-PDF summary with the Apple Foundation Model
- Screenshot file → OCR → answer
- Folder organization: preview, approval, move, verify, undo; rejection leaves files untouched
- Markdown report workflow with approval and saved-file verification
- Out-of-scope actions refused before an approval is shown; emergency stop with an approval open
- MLX text (Qwen3 0.6B), vision (SmolVLM2 500M), embeddings (BGE small)
- Model download → hash verification → load → delete (opt-in network test, run once)
- Main screens rendered offscreen and inspected (home, approval, chat, models, organizer, settings)

## Implemented, NOT yet verified

Needs a person at the Mac:

- [ ] Click through the live app (computer use was held by another session while this was built)
- [ ] Option+Space palette, menu bar item, execution overlay
- [ ] Live window/display capture (Screen Recording)
- [ ] Push-to-talk voice (Microphone + Speech Recognition)
- [ ] Reading and pressing controls in another app (Accessibility); gated test is ready
- [ ] XCUITests (compile, never run)
- [ ] Whisper transcription (integrated; model not downloaded yet; end-to-end test is ready)
- [ ] Person/cat/dog bounding boxes on a real photo (detectors are wired in; no suitable test photo has been run)
- [ ] Signing and notarization

## Remaining work

See ROADMAP.md.

## Known limitations

- No shared image-text embedding space; images are searchable via OCR text and Apple's classifier labels
- Object detection is limited to Apple's built-in people, cat and dog detectors
- `AXChangeObserver` is not wired into the UI
- Global shortcut is chosen from presets
- A run of a Shortcut cannot be verified by AgentMac
- Four catalog models are listed but have not been run (MODEL_COMPATIBILITY.md)

## Model dependencies

None required with Apple Intelligence enabled. MLX models are optional downloads.

## Performance

Measured values are in BENCHMARKS.md.
