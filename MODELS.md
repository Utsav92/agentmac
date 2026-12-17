# Models

- **Default:** Apple Foundation Model, on device, text only, no download.
- **Optional:** MLX models from the catalog in `Intelligence/ModelManagement/ModelCatalog.swift`. Nothing downloads until you press Download and confirm.
- **Embeddings:** Apple `NLEmbedding` by default, BGE Small EN as an optional download (noticeably better retrieval in our small test, see BENCHMARKS.md).

Downloads come from Hugging Face at a pinned commit. Each file is checked against the repository's SHA-256 (LFS) or git blob hash; downloads resume with HTTP Range. Only allow-listed data files are fetched (weights, tokenizer, JSON config). Remote model code is never downloaded or executed.
