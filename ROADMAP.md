# Roadmap

In rough priority order:

1. Manual verification of TCC-gated features (capture, Accessibility, voice) and a run of the XCUITests.
2. Wire `AXChangeObserver` into the execution overlay for live UI-change detection.
3. Shared image-text embeddings (MobileCLIP or SigLIP), for open-vocabulary image search. Today images are matched on OCR text and Apple's classifier labels.
4. Object detection beyond Apple's built-in people/cat/dog detectors (custom Core ML model).
5. Free-form global shortcut recorder (currently a choice of presets).
6. Signed, notarized release.
