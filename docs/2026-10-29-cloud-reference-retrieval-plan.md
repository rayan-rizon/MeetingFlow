# Cloud semantic search for reference documents — plan

Date: 2026-10-29. Status: **built** (proxy route deployed; Rust core, Mac and Windows wired; Windows not compiled on Mac). Model choice measured, not assumed. See "As built" at the end for what changed from the plan after live calibration.

## Why

Reference documents are retrieved with BM25 only (`shared/crates/core/src/reference_documents.rs`).
Questions asked in meetings rarely reuse the document's words, so the right passage often never
reaches the prompt:

| Benchmark (`scripts/retrieval-eval/`) | BM25 today | voyage-4-lite |
|---|---|---|
| Basic, 28 questions — right passage first | 13 | 26 |
| Hard, 20 questions — right passage first | 3 | 18 |
| Right passage in the top 3 (what the prompt gets), all 48 | 19 | **48** |

BM25 was scored generously: a hit counts when the gold paragraph is anywhere inside its
~1,000-character chunk. It is also blind across languages: a Bengali question about an English
CV, or an English question about a Bengali FAQ, scores 0.

## Model decision: `voyageai/voyage-4-lite` via OpenRouter

Measured 2026-10-29 from a temporary function in the ai-proxy region (ap-southeast-1), same
OpenRouter key and route production would use. 48 questions in English, noisy speech-to-text,
Bengali, Banglish, Hindi, French and Spanish. Raw results: `scripts/retrieval-eval/results-*.json`.

| Model | $/1M tok | Right first (of 48) | In top 3 | Query p50 / p90 (edge→OpenRouter) | Full 5-doc library, once |
|---|---|---|---|---|---|
| voyage-4 | 0.06 | 47 | 48 | 765–797 / ~970 ms | ~22 credits |
| **voyage-4-lite** | **0.02** | **44** | **48** | **736–773 / ~970 ms** | **~7.4 credits** |
| qwen3-embedding-8b | 0.01 | 46 | 48 | 2,000–3,000 / 7,500 ms (Nebius) | ~3.7 credits |
| nemotron-3.5-embed-8b:free | 0 | 45 | 47 | 656–676 / ~900 ms | 0 (free tier is rate-limited, not for production) |
| pplx-embed-v1-0.6b | 0.004 | 43 | 47 | 682–720 / ~920 ms | ~1.5 credits |
| bge-m3 | 0.01 | 42 | 46 | 825–854 / ~1,250 ms | ~2.5 credits |
| text-embedding-3-large | 0.13 | 41 | 44 | 1,105–1,220 / ~1,580 ms | ~49 credits |
| multilingual-e5-large | 0.01 | 36 | 48 | 1,560–1,850 / ~2,860 ms | ~2.5 credits |
| text-embedding-3-small | 0.02 | 29 | 35 | 1,050–1,100 / ~1,340 ms | ~7.6 credits |
| qwen3-embedding-4b | 0.02 | — | — | 25 of 28 calls rate-limited (429, single provider) | — |

- voyage-4-lite gets every question's passage into the top 3 (the prompt sends 3), at a third of
  voyage-4's price and the same latency. voyage-4 is the upgrade path if top-1 matters later.
- text-embedding-3-small is weak in Bengali (5/19 Bengali/Banglish questions right first).
- Qwen3-8B is accurate but too slow and spiky for a live path; Qwen3-4B was mostly refused.
- Gemini embeddings were excluded (Gemini is removed everywhere; also $0.15–0.20/M).
- Every OpenRouter embedding response carries `usage.cost`, so settlement works like answers.

"Full library" is the cap: 5 documents × 150,000 characters. A CV plus a pricing sheet
(~10k characters) costs ~0.1 credit to index.

## Latency budget

- Device → Singapore edge: p50 240–390 ms from a Mac in Dhaka (two runs).
- Edge → OpenRouter → Voyage: p50 ~750 ms, p90 ~970 ms.
- So a serial query embedding would add ~1.0–1.2 s to the first word. It must not be serial.
- Jev decision, which already runs before every live answer: p50 0.78 s, p90 2.3 s server time
  (288 calls, last 7 days). Started together, the embedding is hidden behind Jev in most turns.
- Hard deadline: when the prompt is ready and the vector is not, wait at most ~250 ms, then answer
  with BM25 alone. A late vector never blocks an answer.

## Billing

- Real cost per question: ~15 tokens × $0.02/M ≈ $0.0000003 (≈0.0004 credit).
- The proxy floors every settled request at **0.1 credit** (`roundCreditsUp`). Metering each query
  embedding as its own request would charge ~250× its cost: ~10 credits per 100-answer meeting.
- So: query embeddings are **not billed per call**. They go through the rate-limit bucket
  (`consume_request_budget`, priority `background`) and are logged for cost tracking. A whole
  meeting's query embeddings cost under $0.0001.
- Document indexing is billed like any request: reserve, settle on `usage.cost` (≥0.1 credit per
  upload batch). Worst case ~7.4 credits for a full library, once.

## Implementation steps

1. **Proxy: `openrouter_embed` route** (`supabase/functions/ai-proxy/`)
   - Allowlist `voyageai/voyage-4-lite` only; `input_type` `query` | `document`.
   - Caps: ≤128 inputs per call, ≤2,000 characters each, ≤150k characters per call.
   - `document` calls: reserve and settle on `usage.cost`. `query` calls: one input, ≤500
     characters, bucket-limited, settled at 0 with tokens and cost logged.
   - No output moderation (nothing is generated). Unit tests next to `answer-models.test.ts`.
   - Deploy before any app ships the client side.

2. **Rust core: smaller chunks + hybrid ranking** (`shared/crates/core/src/reference_documents.rs`)
   - Chunks of one paragraph, ~300–600 characters, instead of packing to 1,000. Embeddings rank
     paragraphs precisely, and three short excerpts make a smaller prompt than three 1,000-character ones.
   - `ReferenceLibrary` accepts stored chunk vectors (`Vec<f32>`, unit-normalised, model id).
   - New `relevant_excerpts_hybrid(query, query_vector: Option<Vec<f32>>, max)`: Reciprocal Rank
     Fusion of BM25 and cosine ranks (k = 60). With no vector it equals today's BM25 path.
   - Relevance floor on cosine, calibrated on the benchmark, so small talk still returns nothing
     (keep `small_talk_finds_nothing` green).
   - Fix while there: `terms_of` splits Bengali words at the virama (U+09CD is not alphanumeric),
     which fragments conjuncts for BM25.
   - `prompt_section` takes the optional vector; `build_prompt_for_turn_with_references` passes it.
   - Regenerate the Swift and C# bindings.

3. **Indexing on both apps** (`ReferenceDocumentStore.swift`, Windows `ReferenceDocumentStore`)
   - On add, and once for existing documents: chunk in Rust, embed in batches of 64 in the
     background, store vectors with the document inside the existing encrypted file (`LocalDataProtection`),
     keyed by model id + chunk hash. Float16 storage: a full library is ~3 MB.
   - Settings row shows "Indexing…" then nothing. On failure, documents still work through BM25,
     and indexing retries on the next launch or meeting start.
   - Changing the model later means re-indexing (vectors from different models cannot be compared).

4. **Live query vector**
   - Mac: start the query embedding when the turn is committed, in parallel with
     `LiveTurnDecisionClient.decide`, and on manual Ask. Windows: same in `LiveTurnRouting.cs`.
   - Only when the active profile has indexed documents. Cache vectors by normalised question text (LRU 64).
   - Deadline as above; log `RETRIEVAL hybrid|bm25-fallback ms=` for tuning.

5. **Privacy**
   - At index time the full document text goes to Voyage AI (MongoDB) through OpenRouter. Today only
     the top three excerpts per question leave the device. Say this in the upload sheet and the
     privacy page. Check that OpenRouter's zero-data-retention routing can be required for this route.

6. **Verification**
   - Move the benchmark runner into `scripts/retrieval-eval/` against the real `openrouter_embed`
     route (datasets are already there). Gate: in the top 3 for ≥47/48, BM25 fallback still matches today.
   - Rust unit tests for fusion, the floor, Bengali tokenising and the no-vector path.
   - Debug route `meetingflow://debug/references?q=` prints the hybrid ranks and which path ran.
   - Live check on Mac with a Bengali question about an English CV during a meeting; Windows build
     and the same check on the PC.

## Effort and order

Proxy (½ day) → Rust core and bindings (1 day) → Mac indexing and live path (1 day) → Windows (1 day,
build on the PC) → eval and live checks (½ day). Proxy first, because apps without it fall back to BM25.

## Not doing

- On-device embedding models (decided 2026-10-29: cloud is cheaper to ship and better in Bengali).
- Rerankers: the competitor's own numbers show ~+0.01–0.03 MRR for 30–100 ms per answer.
- A second embedding provider as a live fallback: BM25 is the fallback. Revisit with
  pplx-embed-v1-0.6b (Perplexity, 47/48 in top 3) if Voyage availability becomes a problem.

## As built (2026-10-29)

- **Proxy** `openrouter_embed` (`supabase/functions/ai-proxy/embeddings.ts`), deployed. `query` calls touch no
  database: admission and credit holds are database transactions, and the proxy's own timing logs show
  them taking 70–700 ms normally and 2–7.5 s in stalls (`admission;dur=4820,reserve;dur=7501`).
  `document` batches use the credit hold + settle functions only — `admit_ai_request` hard-codes its
  request types, the credit functions do not, so **no migration was needed**. Vectors travel as
  base64 float32; edge CPU limits killed a worker parsing large JSON vector arrays.
- **Rust** (`reference_documents.rs`): one paragraph per chunk (paragraphs under 100 characters join
  the next), stable FNV-1a chunk keys, `ReferenceLibrary.withVectors`, `relevant_excerpts_hybrid`
  (RRF of BM25 and cosine), `ContextManager.reference_query_for_turn` (the exact text to embed),
  Bengali/Hindi conjuncts kept whole in BM25.
- **Calibration from the live route** (`meetingflow://debug/reference-eval`): merging 4–5 paragraphs
  per chunk dragged correct cross-language matches to 0.16–0.21 cosine, below small talk (≤ 0.30). With
  paragraph chunks, correct passages still score as low as 0.172 when the question is in another
  language, yet rank first — so the floor is 0.15 (cuts only the clearly unrelated), the band is 0.08
  below the best (every correct passage was within 0.05), and with a vector a word-only match must
  also clear the floor ("a five minute break" no longer pulls in "a team of five engineers").
- **Live path**: the query embedding starts in `decideRoute` / `DecideRouteAsync` beside Jev; the live
  answer waits at most 300 ms for it; every other prompt build reads the cache.
- **Storage**: `<profile>.vectors.json` beside the documents, encrypted with `LocalDataProtection`,
  keyed by model id; vectors for chunks that no longer exist are pruned.
