# Model compatibility

| Model | Kind | Download | License | Status |
|---|---|---|---|---|
| Apple Foundation Model | language | none | macOS | Run: summaries with citations, screenshot Q&A, reports |
| Qwen3 0.6B 4-bit | language | 351 MB | Apache-2.0 | Run: load, stream, cancel, unload |
| SmolVLM2 500M | vision | 1,020 MB | Apache-2.0 | Run: image description |
| BGE Small EN v1.5 | embedding | 135 MB | MIT | Run: including download + verify + delete through the app's downloader |
| Whisper Base (Core ML) | speech | 150 MB | MIT weights, Apache-2.0 tokenizer | Run: download, verify, load, transcribed synthesized speech correctly (live microphone not tested) |
| Qwen2.5 1.5B Instruct 4-bit | language | 880 MB | Apache-2.0 | Run: download, load, text generation |
| Qwen3 4B 4-bit | language | 2,279 MB | Apache-2.0 | Run: download, load, text generation |
| Qwen2.5-VL 3B 4-bit | vision | 3,090 MB | Qwen Research License (**non-commercial**) | Run: download, load, identified a zebra photo |
| Gemma 3 4B IT QAT 4-bit | vision | 3,035 MB | Gemma Terms of Use (check before use) | Run: download, load, identified a zebra photo |

Known issue: in mlx-swift-lm 2.31.3 a repetition penalty crashes generation when image tokens are present, so AgentMac disables it for image prompts.

## Dependency licenses

Pinned in `Package.resolved`. MIT: WhisperKit 1.1.1, mlx-swift 0.31.6, mlx-swift-lm 2.31.3, eventsource 1.6.1, yyjson 0.12.0. Apache-2.0: swift-transformers 1.2.1, swift-huggingface 0.13.0, swift-jinja 2.5.2, swift-collections 1.7.8, swift-crypto 4.5.2, swift-asn1 1.8.1, swift-argument-parser 1.8.2, swift-numerics 1.1.1.
