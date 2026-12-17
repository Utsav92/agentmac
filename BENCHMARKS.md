# Benchmarks

Measured, not estimated. One M5 Pro, one session, Debug build; expect different numbers elsewhere. Regenerate with `Scripts/benchmark.sh`.


Generated 17 Dec 2026 at 1:03 PM by `Scripts/benchmark.sh` on Version 27.0 (Build 26A425), 24 GB RAM, Debug build. Single machine, single session.

| Measurement | Result | Conditions |
|---|---|---|
| Foundation Models: first streamed text | 0.70 s | new session, after system model is resident |
| Foundation Models: output rate | 322 chars/s | the framework does not expose token counts |
| Qwen3 0.6B 4-bit: model load | 0.80 s | from local disk |
| Qwen3 0.6B 4-bit: first-token latency | 0.03 s | first run after load |
| Qwen3 0.6B 4-bit: generation speed | 124 tokens/s | 110 tokens, temperature 0 |
| Vision OCR latency (median) | 90 ms | 1000×560 image, 4 lines, 15 runs, warm |
| Screenshot → answer, end to end | 0.99 s | OCR + tables + Foundation Models, ≤80 tokens, one run |
| Apple NLEmbedding: embedding throughput | 210 passages/s | 200 short passages, unbatched |
| Apple NLEmbedding: hybrid retrieval accuracy | top-1 5/10, top-3 8/10 | 10 documents, 10 paraphrased queries; a smoke test, not a benchmark suite |
| BGE small en v1.5: embedding throughput | 140 passages/s | 200 short passages, unbatched |
| BGE small en v1.5: hybrid retrieval accuracy | top-1 8/10, top-3 10/10 | 10 documents, 10 paraphrased queries; a smoke test, not a benchmark suite |
| Index 1,000 text files | 9.4 s | 1000 files, Apple embedding, cold |
| Re-index, nothing changed | 0.1 s | hash check only |
| Indexed search latency (median) | 55 ms | 1,000 documents, hybrid, includes permission filtering |
| Organizer workflow completion | 100/100 | classify → preview → approve → move → verify, 10 ms per run incl. setup |
| Test process memory after all of the above | 657.9 MB | includes MLX models that were loaded |

## Not measured

Energy impact, command-palette open latency, live screen-capture latency, speech latency, and detailed throughput for models other than those in the table above.
