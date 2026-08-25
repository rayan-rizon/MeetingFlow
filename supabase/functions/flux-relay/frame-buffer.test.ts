import assert from "node:assert/strict";
import { BoundedAudioFrameBuffer } from "./frame-buffer.ts";

function run() {
  const buffer = new BoundedAudioFrameBuffer(6);
  const first = new Uint8Array([1, 2, 3]).buffer;
  const second = new Uint8Array([4, 5]).buffer;

  assert.equal(buffer.enqueue(first), true);
  assert.equal(buffer.enqueue(second), true);
  assert.deepEqual(
    buffer.drain().map((frame) => [...new Uint8Array(frame)]),
    [[1, 2, 3], [4, 5]],
    "audio captured before the provider opens must flush in order"
  );
  assert.equal(buffer.byteLength, 0);

  assert.equal(buffer.enqueue(new Uint8Array([1, 2, 3, 4, 5, 6]).buffer), true);
  assert.equal(
    buffer.enqueue(new Uint8Array([7]).buffer),
    false,
    "the relay must reject audio beyond its bounded pre-provider queue"
  );
  assert.equal(buffer.byteLength, 6);
}

const runtime = globalThis as typeof globalThis & {
  Deno?: { test(name: string, test: () => void): void };
};

if (runtime.Deno) {
  runtime.Deno.test("Flux relay buffers audio until the provider is ready", run);
} else {
  run();
  console.log("Flux relay frame-buffer tests passed");
}
