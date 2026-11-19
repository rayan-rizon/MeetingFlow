import { strict as assert } from "node:assert";
import { parseWavDurationSeconds, wavDurationFloorSeconds } from "./wav-duration.ts";

// Batch STT is billed from this number, so every case here is a pricing test as
// much as a parsing one. Each forgery below reserved 0.1 credits for a
// 4.4-minute clip before the fields were recomputed rather than trusted — a 92x
// under-charge, repeatable until the plan's credit allowance ran out.

const SAMPLE_RATE = 16_000;
const CHANNELS = 1;
const BITS = 16;
const HONEST_BYTE_RATE = SAMPLE_RATE * CHANNELS * (BITS / 8);

function buildWav(options: {
  byteRate?: number;
  dataSize?: number;
  pcmBytes: number;
  sampleRate?: number;
  channels?: number;
  bits?: number;
}): Uint8Array {
  const sampleRate = options.sampleRate ?? SAMPLE_RATE;
  const channels = options.channels ?? CHANNELS;
  const bits = options.bits ?? BITS;
  const pcm = options.pcmBytes;
  const buffer = new Uint8Array(44 + pcm);
  const view = new DataView(buffer.buffer);
  const ascii = (offset: number, text: string) => {
    for (let i = 0; i < text.length; i++) buffer[offset + i] = text.charCodeAt(i);
  };

  ascii(0, "RIFF");
  view.setUint32(4, 36 + pcm, true);
  ascii(8, "WAVE");
  ascii(12, "fmt ");
  view.setUint32(16, 16, true);
  view.setUint16(20, 1, true);
  view.setUint16(22, channels, true);
  view.setUint32(24, sampleRate, true);
  view.setUint32(28, options.byteRate ?? sampleRate * channels * (bits / 8), true);
  view.setUint16(32, channels * (bits / 8), true);
  view.setUint16(34, bits, true);
  ascii(36, "data");
  view.setUint32(40, options.dataSize ?? pcm, true);
  return buffer;
}

const TEN_SECONDS = 10 * HONEST_BYTE_RATE;

// An honest capture from the desktop client must be priced exactly as before.
const honest = buildWav({ pcmBytes: TEN_SECONDS });
assert.equal(parseWavDurationSeconds(honest), 10);

// `fmt.byteRate` is redundant — decoders derive it — so it is recomputed, not
// read. Declaring 2^32-1 previously collapsed the duration to ~0.002s.
const forgedByteRate = buildWav({ pcmBytes: TEN_SECONDS, byteRate: 0xFFFFFFFF });
assert.equal(parseWavDurationSeconds(forgedByteRate), 10);

// Shrinking the `data` chunk size while still shipping the audio must not
// shrink the bill: a decoder reading to EOF transcribes every byte present.
const forgedDataSize = buildWav({ pcmBytes: TEN_SECONDS, dataSize: 64 });
assert.equal(parseWavDurationSeconds(forgedDataSize), 10);

// A zero byte rate is not a divide-by-zero and not a free request.
const zeroByteRate = buildWav({ pcmBytes: TEN_SECONDS, byteRate: 0 });
assert.equal(parseWavDurationSeconds(zeroByteRate), 10);

// Out-of-range format fields are treated as unparseable rather than believed.
for (const bogus of [
  buildWav({ pcmBytes: TEN_SECONDS, sampleRate: 1 }),
  buildWav({ pcmBytes: TEN_SECONDS, sampleRate: 4_000_000 }),
  buildWav({ pcmBytes: TEN_SECONDS, channels: 9 }),
  buildWav({ pcmBytes: TEN_SECONDS, bits: 7 }),
]) {
  assert.equal(parseWavDurationSeconds(bogus), null);
}

// Renaming the fmt chunk removes the format entirely.
const noFmt = buildWav({ pcmBytes: TEN_SECONDS });
noFmt.set([0x58, 0x58, 0x58, 0x58], 12);
assert.equal(parseWavDurationSeconds(noFmt), null);

// …and an unparseable header is billed at the floor the bytes imply, never the
// one second the old `?? 1` fallback charged.
const floor = wavDurationFloorSeconds(noFmt.byteLength);
assert.ok(floor > 1, `floor ${floor} must exceed the old 1s fallback`);
// 48 kHz stereo 16-bit is the densest accepted PCM, so the floor is the
// shortest duration those bytes could possibly encode.
assert.equal(floor, TEN_SECONDS / (48_000 * 2 * 2));

// Non-WAV and truncated payloads stay null so the caller applies the floor.
assert.equal(parseWavDurationSeconds(new Uint8Array(10)), null);
assert.equal(parseWavDurationSeconds(new Uint8Array(64)), null);

// The floor never prices a valid header below what its own bytes imply.
const denseClaim = buildWav({ pcmBytes: TEN_SECONDS, sampleRate: 48_000, channels: 2 });
assert.ok((parseWavDurationSeconds(denseClaim) ?? 0) >= wavDurationFloorSeconds(denseClaim.byteLength));

// A data chunk declaring more bytes than the payload holds (streaming 0xFFFFFFFF,
// or remaining + 1) is billed for every byte present, never routed to the floor.
for (const dataSize of [0xFFFFFFFF, TEN_SECONDS + 1]) {
  assert.equal(parseWavDurationSeconds(buildWav({ pcmBytes: TEN_SECONDS, dataSize })), 10, `dataSize ${dataSize}`);
}
const lowRateOverclaim = buildWav({ pcmBytes: 1_048_000, sampleRate: 8_000, bits: 8, dataSize: 0xFFFFFFFF });
assert.ok((parseWavDurationSeconds(lowRateOverclaim) ?? 0) > 60, "8 kHz 8-bit overclaim must exceed the 60s cap");

// Compressed codecs are not priced as PCM.
const adpcm = buildWav({ pcmBytes: TEN_SECONDS });
new DataView(adpcm.buffer).setUint16(20, 2, true);
assert.equal(parseWavDurationSeconds(adpcm), null);
const mp3 = buildWav({ pcmBytes: TEN_SECONDS });
new DataView(mp3.buffer).setUint16(20, 0x55, true);
assert.equal(parseWavDurationSeconds(mp3), null);

console.log("wav duration billing tests passed");
