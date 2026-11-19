// Billable duration of an uploaded WAV payload, isolated from `index.ts` so the
// forgery cases below can be exercised without standing up the Edge Function.

export function decodeASCII(data: Uint8Array, start: number, length: number): string {
  return new TextDecoder("ascii").decode(data.subarray(start, start + length));
}

/**
 * The billable duration of an uploaded WAV payload.
 *
 * Nothing a caller declares in the header is trusted on its own. The proxy
 * bills batch STT from this number, so every field that feeds it is either
 * recomputed or bounded by the bytes actually received:
 *
 *   - `fmt.byteRate` (offset 28) is IGNORED and recomputed from sample rate,
 *     channel count and bit depth. It is a redundant field that decoders derive
 *     for themselves, so declaring 2^32-1 used to collapse the duration to zero
 *     while the provider still transcribed the whole clip.
 *   - The `data` chunk size is clamped UP to the bytes actually present after
 *     its header, so shrinking it to 64 while appending minutes of audio no
 *     longer shrinks the bill.
 *   - The recomputed format fields are range-checked; anything outside what the
 *     capture pipeline can produce is treated as unparseable.
 *
 * All three forgeries reserved 0.1 credits for a 4.4-minute clip — a 92x
 * under-charge, repeatable until the plan's credit allowance ran out.
 */
const MIN_WAV_SAMPLE_RATE = 8_000;
const MAX_WAV_SAMPLE_RATE = 48_000;
const ALLOWED_WAV_BIT_DEPTHS = new Set([8, 16, 24, 32]);
// The densest PCM this endpoint will accept (48 kHz stereo 16-bit). Dividing a
// payload by this yields the SHORTEST real duration those bytes can represent,
// which is the safe floor to bill when a header cannot be trusted at all.
const WAVE_FORMAT_PCM = 1;
const WAVE_FORMAT_EXTENSIBLE = 0xFFFE;
const MAX_WAV_BYTES_PER_SECOND = MAX_WAV_SAMPLE_RATE * 2 * 2;

export function hasWavSignature(audioData: Uint8Array): boolean {
  return decodeASCII(audioData, 0, 4) === "RIFF"
    && decodeASCII(audioData, 8, 4) === "WAVE";
}

/** Duration floor implied by payload size alone. Cannot be forged. */
export function wavDurationFloorSeconds(byteLength: number): number {
  return Math.max(0, byteLength - 44) / MAX_WAV_BYTES_PER_SECOND;
}

export function parseWavDurationSeconds(audioData: Uint8Array): number | null {
  const floor = wavDurationFloorSeconds(audioData.byteLength);
  if (audioData.length < 44) return null;
  const view = new DataView(audioData.buffer, audioData.byteOffset, audioData.byteLength);
  if (!hasWavSignature(audioData)) return null;

  let offset = 12;
  let derivedByteRate: number | null = null;
  let audioBytes: number | null = null;
  let sawFmt = false;

  while (offset + 8 <= audioData.length) {
    const chunkId = decodeASCII(audioData, offset, 4);
    const declaredSize = view.getUint32(offset + 4, true);
    const chunkDataStart = offset + 8;
    const remaining = audioData.length - chunkDataStart;

    if (chunkId === "data") {
      // A decoder reads to EOF whatever the header claims (streaming WAVs declare
      // 0xFFFFFFFF), so every byte present is billed. A header that was allowed to
      // overshoot the payload used to abort the walk here and skip this line.
      audioBytes = remaining;
      break;
    }
    if (declaredSize > remaining) break;

    if (chunkId === "fmt " && declaredSize >= 16) {
      if (sawFmt) return null;
      sawFmt = true;
      const audioFormat = view.getUint16(chunkDataStart, true);
      const channels = view.getUint16(chunkDataStart + 2, true);
      const sampleRate = view.getUint32(chunkDataStart + 4, true);
      const bitsPerSample = view.getUint16(chunkDataStart + 14, true);
      // Only linear PCM is priced from sample rate x width. A compressed codec
      // packs far more audio per byte, so pricing it as PCM under-bills it.
      const extensiblePcm = audioFormat === WAVE_FORMAT_EXTENSIBLE && declaredSize >= 40 &&
        view.getUint16(chunkDataStart + 24, true) === WAVE_FORMAT_PCM;
      if (audioFormat !== WAVE_FORMAT_PCM && !extensiblePcm) return null;
      if (
        (channels === 1 || channels === 2) &&
        sampleRate >= MIN_WAV_SAMPLE_RATE && sampleRate <= MAX_WAV_SAMPLE_RATE &&
        ALLOWED_WAV_BIT_DEPTHS.has(bitsPerSample)
      ) {
        derivedByteRate = sampleRate * channels * (bitsPerSample / 8);
      }
    }

    offset = chunkDataStart + declaredSize + (declaredSize % 2);
  }

  if (derivedByteRate == null || derivedByteRate <= 0 || audioBytes == null) return null;
  // The floor still applies: a valid-looking header must never price a payload
  // below the shortest duration those bytes could possibly encode.
  return Math.max(audioBytes / derivedByteRate, floor);
}

