# Architecture

Layers, top to bottom. Each depends only on those below it.

| Layer | Folder | Responsibility |
|---|---|---|
| Presentation | `App`, `Features`, `DesignSystem` | SwiftUI views, windows, menu bar, palette, approval UI |
| Agent | `Agent` | Intent classification, planning, plan validation, state machine, execution |
| Tools | `Tools` | Typed tool registry and executor; the only path from a plan to an effect |
| Permissions | `Permissions` | Resource scopes, risk policy, single-use approvals, grants |
| Automation | `Automation` | Safe file operations, undo, Accessibility, ScreenCaptureKit, workflows |
| Intelligence | `Intelligence`, `Retrieval`, `Memory` | Foundation Models, MLX, OCR, speech, embeddings, hybrid search, memory |
| Data | `Data`, `Domain`, `Core` | SwiftData, SQLite/FTS5, value types, provider protocols, crypto, paths |

Key decisions:

- **Models propose, code disposes.** Model output is text or a Codable plan. A plan is validated against the registry and can only reach the system through `ToolExecutor`, which re-checks scope, capability and approval for every step.
- **One scope object per task.** Paths are canonicalized (symlinks resolved) and checked against what the user attached or granted.
- **Providers are protocols** (`Domain/Protocols/Providers.swift`), so Apple and MLX backends are interchangeable and tests can inject deterministic fakes. Production has no fake responses.
- **Two stores.** SwiftData for app records; raw SQLite for the document index, because FTS5 is needed.
- Swift 6 language mode with strict concurrency.
