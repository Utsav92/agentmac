# Privacy

- Inference, OCR, embeddings, search and speech recognition run on the Mac. Speech is configured with `requiresOnDeviceRecognition`; if on-device recognition is unavailable, voice input is refused. With the optional Whisper engine, audio is written to a temporary file that is deleted after transcription or cancellation.
- AgentMac's own network requests are model downloads from huggingface.co, started by you. A shortcut you approve may use the network itself.
- No analytics or telemetry.
- Data lives in `~/Library/Application Support/AgentMac` (or `AGENTMAC_DATA_DIR`). The document index contains extracted text from folders you indexed and is **not encrypted** beyond FileVault. Memory entries are encrypted.
- Private sessions do not persist conversations. No background or hidden recording exists; capture and microphone are user-initiated.
