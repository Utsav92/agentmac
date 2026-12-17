# Roadmap

In rough priority order:

1. Manual verification of TCC-gated features (capture, Accessibility, voice) and a run of the XCUITests.
2. Resume button for interrupted tasks (the engine already writes checkpoints).
3. Wire `AXChangeObserver` into the execution overlay for live UI-change detection.
4. Shared image-text embeddings (MobileCLIP or SigLIP). Today images are searchable through their OCR text only.
5. Core ML object detection for screen understanding.
6. Local Whisper as an alternative speech backend.
7. Free-form global shortcut recorder (currently a choice of presets).
8. Signed, notarized release.
