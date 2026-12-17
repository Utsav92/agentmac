# Roadmap

In rough priority order:

1. Manual verification of TCC-gated features (capture, Accessibility, voice) and a run of the XCUITests.
2. End-to-end run of the Whisper speech engine and of the four untested catalog models.
3. Wire `AXChangeObserver` into the execution overlay for live UI-change detection.
4. Shared image-text embeddings (MobileCLIP or SigLIP), for open-vocabulary image search. Today images are matched on OCR text and Apple's classifier labels.
5. Object detection beyond Apple's built-in people/cat/dog detectors (custom Core ML model).
6. Free-form global shortcut recorder (currently a choice of presets).
7. Signed, notarized release.
