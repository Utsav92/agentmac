# Database

**SwiftData** (`AgentMac.store`, `SchemaV1` with a migration plan): `Conversation`, `Message`, `AgentTaskRecord`, `AgentStepRecord`, `MemoryRecord`, `ModelRecord`, `WorkflowRecord`, `PermissionGrant`, `ActionApproval`, `FileOperation`, `ActivityRecord`. Definitions: `Data/SwiftData/Entities.swift`.

**SQLite** (document index, `Retrieval/HybridRetriever.swift`): `documents`, `chunks` (text + embedding), and `chunks_fts`, an external-content FTS5 table kept in sync by triggers. Search fuses BM25 and vector similarity with reciprocal rank fusion, filtered by the caller's resource scope. Images are indexed as their OCR text plus classifier labels and detected objects. Re-indexing skips files whose content hash has not changed.
