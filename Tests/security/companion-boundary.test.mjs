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
    if (!elements.has(id)) elements.set(id, { style: {}, classList: { add() {}, remove() {}, toggle() {}, contains() { return false; } }, addEventListener() {}, setAttribute() {}, focus() {}, appendChild() {}, querySelector() { return element("child"); }, querySelectorAll() { return []; }, dataset: {}, files: [], value: "", disabled: false, innerHTML: "", textContent: "", scrollTop: 0, scrollHeight: 0 });
    return elements.get(id);
  };
  let socket;
  const key = Buffer.alloc(32, 7);
  const context = createContext({
    // The page copies its own <link rel="icon"> onto the logo, so the stub answers a selector too.
    document: { getElementById: element, querySelector: selector => element(selector), addEventListener() {}, body: element("body") },
    navigator: {}, location: { hash: "#key=" + key.toString("base64url"), protocol: "http:", host: "test.invalid" },
    URLSearchParams, TextEncoder, TextDecoder, Uint8Array, atob, btoa,
    setTimeout() {}, clearTimeout() {}, setInterval() {}, clearInterval() {}, requestAnimationFrame(fn) { fn(); },
    WebSocket: class { static OPEN = 1; constructor(url, protocol) { this.url = url; this.protocol = protocol; socket = this; } },
  });
  runInContext(script, context);
  await new Promise(resolve => setImmediate(resolve));
  // What the page would show: the saved answers, the answer being written, the transcript lines.
  // Read through JSON, because values made inside the vm context fail a cross-realm deepEqual.
  const shown = () => JSON.parse(runInContext("JSON.stringify({ answers: answers.map(a => a.text), live: live && live.text, turns: turns.map(t => t.text) })", context));
  const nothing = { answers: [], live: null, turns: [] };
  assert.equal(socket.url, "ws://test.invalid/ws"); // Availability retained by user choice.
  assert.match(socket.protocol, /^mf\.v1\./);
  // Checked after each message: session_reset clears everything, so looking only at the end
  // state would pass even if the messages before it had been accepted.
  for (const type of ["token", "complete", "generating", "transcript_final", "session_reset"]) {
    await socket.onmessage({ data: JSON.stringify({ type, text: "FORGED" }) });
    assert.deepEqual(shown(), nothing, `a plaintext ${type} message changed what the page shows`);
  }
  await socket.onmessage({ data: "not JSON" });
  assert.deepEqual(shown(), nothing);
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
  assert.deepEqual(shown(), nothing);
  await socket.onmessage({ data: JSON.stringify(frame) });
  assert.deepEqual(shown(), { ...nothing, answers: ["Verified native answer"] });
});
