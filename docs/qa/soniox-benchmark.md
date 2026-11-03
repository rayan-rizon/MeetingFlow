# Soniox provider regression benchmark

This is an opt-in, paid provider test. Use recordings you are authorized to send
to Soniox; keep audio and raw results outside Git. It does not replace the native
app acceptance checklist in `stt-regression-contract.md`.

```sh
uv run --with-requirements scripts/requirements-stt-benchmark.txt python Tests/benchmark_soniox_test.py
SONIOX_ONLY=1 SONIOX_MODELS=stt-rt-v5,stt-rt-v6 \
SONIOX_ENDPOINT_DELAYS=1000 RUNS=3 REQUIRE_EXACT_MODEL=stt-rt-v6 \
uv run --with-requirements scripts/requirements-stt-benchmark.txt \
python scripts/benchmark-soniox-live.py /absolute/path/manifest.json
```

The key is read from `SONIOX_API_KEY` or `~/.soniox_key` and never printed.
The legacy WAV-directory interface and endpoint-sensitivity sweeps remain
available. `SONIOX_ONLY=1` explicitly excludes Deepgram even if a key exists.

Example external manifest:

```json
{"fixtures":[
  {"name":"quiet-reply","path":"reply.wav","reference":"Yes, that is correct.",
   "language":"en","diarization":false,"speech_start_s":0.4,"speech_end_s":2.1},
  {"name":"echo-only","path":"echo.pcm","reference":"","language":"en"}
]}
```

WAV must be mono signed 16-bit PCM at 16 kHz. Raw `.pcm` is assumed to have that
format. Paths are relative to the manifest or absolute. References must be written
independently of the recognizer. Every result includes a PCM SHA-256 hash,
word-error count, reference word count, connection latency, first-caption latency,
endpoint latency and a settled flag. Empty references have no WER; any word is
reported as an insertion. Case and punctuation are excluded from WER; numeric
formatting must be reviewed separately.

Models run sequentially on identical samples, with model order reversed on each
repetition to reduce order bias. Results are summarized per fixture. Setup time is
reported separately; caption/endpoint latency uses sent voiced-frame times at
80 ms resolution. Optional independent speech windows support quiet speech;
otherwise an energy estimate is used and labeled. Do not compare a phantom word's
first-caption latency with another model that correctly waited for real speech.

Soniox is settled only after the provider's `finished` response. Connection and
provider failures return a nonzero exit. `REQUIRE_EXACT_MODEL` additionally makes
missing model results, incomplete streams and any word error a failure for the
chosen model. Older comparison models may fail without failing the chosen model.

Current live evidence is synthetic English TTS, including echo-only, normal and
attenuated candidate speech. It is not a representative real-accent benchmark.
Before release expand the external manifest with consented physical recordings:
headphones/speakers, quiet double-talk, pauses, technical names, numbers and the
languages used by customers. Preserve the corpus/version and PCM hashes with each
run; do not infer general model superiority from the small synthetic set.
