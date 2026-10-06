import { readFileSync } from "node:fs";
import { createContext, runInContext } from "node:vm";
import { createHmac } from "node:crypto";
import { test } from "node:test";
import assert from "node:assert/strict";

test("actual companion receiver rejects plaintext and tampered envelopes; accepts native authenticated frames", async () => {
  const html = readFileSync(new URL("../../Sources/MeetingFlow/Resources/companion.html", import.meta.url), "utf8");
  const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];
  const elements = new Map();
  const element = id => {
    if (!elements.has(id)) elements.set(id, { style: {}, classList: { add() {}, remove() {}, toggle() {}, contains() { return false; } }, addEventListener() {}, innerHTML: "", textContent: "", scrollTop: 0, scrollHeight: 0 });
    return elements.get(id);
  };
  let socket;
  const key = Buffer.alloc(32, 7);
  const context = createContext({
    document: { getElementById: element, addEventListener() {}, body: element("body") },
    navigator: {}, location: { hash: "#key=" + key.toString("base64url"), protocol: "http:", host: "test.invalid" },
    URLSearchParams, TextEncoder, TextDecoder, Uint8Array, atob, btoa,
    setTimeout() {}, clearTimeout() {}, requestAnimationFrame(fn) { fn(); },
    WebSocket: class { static OPEN = 1; constructor(url, protocol) { this.url = url; this.protocol = protocol; socket = this; } },
  });
  runInContext(script, context);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(socket.url, "ws://test.invalid/ws"); // Availability retained by user choice.
  assert.match(socket.protocol, /^mf\.v1\./);
  for (const type of ["token", "complete", "generating", "transcript_final", "session_reset"]) {
    await socket.onmessage({ data: JSON.stringify({ type, text: "FORGED" }) });
  }
  await socket.onmessage({ data: "not JSON" });
  assert.equal(runInContext("currentRawSolution", context), "");
  assert.equal(runInContext("transcriptTurns.length", context), 0);
  const iv = Buffer.alloc(16, 3);
  const plain = Buffer.from(JSON.stringify({ type: "complete", text: "Verified native answer" }));
  const ciphertext = Buffer.from(plain);
  for (let offset = 0, counter = 0; offset < ciphertext.length; counter++) {
    const count = Buffer.alloc(4); count.writeUInt32BE(counter);
    const block = createHmac("sha256", key).update(Buffer.concat([Buffer.from("mf-v1-stream"), iv, count])).digest();
    for (let i = 0; i < block.length && offset < ciphertext.length; i++, offset++) ciphertext[offset] ^= block[i];
  }
  const tag = createHmac("sha256", key).update(Buffer.concat([Buffer.from("mf-v1-frame"), iv, ciphertext])).digest();
  const frame = { type: "encrypted", iv: iv.toString("base64url"), ciphertext: ciphertext.toString("base64url"), tag: tag.toString("base64url") };
  await socket.onmessage({ data: JSON.stringify({ ...frame, tag: "AAAA" }) });
  await socket.onmessage({ data: JSON.stringify({ ...frame, ciphertext: "%%%" }) });
  assert.equal(runInContext("currentRawSolution", context), "");
  await socket.onmessage({ data: JSON.stringify(frame) });
  assert.equal(runInContext("currentRawSolution", context), "Verified native answer");
});
