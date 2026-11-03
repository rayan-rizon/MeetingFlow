import { strict as assert } from "node:assert";
import { fixture, Socket } from "./session-fixture.ts";

Deno.test("admission refusal retires the preconnected socket without audio or a lease", async () => {
  const f = await fixture("nova3", { refused: true, preopened: true });
  assert.equal(f.response.status, 429);
  assert.equal(f.provider.readyState, Socket.CLOSED);
  assert.deepEqual(f.provider.sent, []);
  assert.equal(f.finalizations.length, 0);
  assert.equal(f.clock.pending, 0);
});

Deno.test("startup audio stays ordered and bills only frames forwarded to the provider", async () => {
  const f = await fixture();
  try {
    const first = new Int16Array([1, 2, 3, 4]).buffer;
    const second = new Int16Array([5, 6, 7, 8]).buffer;
    f.client.message(new Blob([first]));
    f.client.message(second);
    await f.flush();
    assert.deepEqual(f.provider.sent, []);
    f.provider.open();
    assert.deepEqual(f.provider.sent, [first, second]);
    f.client.close();
    await f.cleanup();
    assert.deepEqual(f.finalizations, [16 / 32_000]);
  } finally {
    await f.cleanup();
  }
});

Deno.test("provider messages from admission replay after relay readiness exactly once", async () => {
  const frame = JSON.stringify({
    type: "Results",
    channel: { alternatives: [{ transcript: "Hello" }] },
  });
  const f = await fixture("nova3", { preopened: true, earlyFrames: [frame] });
  try {
    assert.deepEqual(f.client.sent, [
      JSON.stringify({ type: "Connected", source: "relay" }),
      frame,
    ]);
    f.provider.message(frame);
    assert.equal(f.client.sent.length, 3);
    assert.deepEqual(f.events.map((e) => e.status), ["ok"]);
  } finally {
    await f.cleanup();
  }
});

Deno.test("Soniox renewal drains pending words before closing and stops new audio", async () => {
  const f = await fixture("soniox");
  try {
    f.provider.open();
    f.clock.advance(110_000);
    assert.equal(f.provider.sent.at(-1), "");
    assert.equal(f.client.readyState, Socket.OPEN);
    f.client.message(new ArrayBuffer(2560));
    await f.flush();
    assert.equal(f.provider.sent.length, 2); // config, then end-of-stream
    f.provider.message(
      JSON.stringify({
        tokens: [{ text: "Final words.", is_final: true }],
        finished: true,
      }),
    );
    await f.cleanup();
    assert.ok(
      f.client.sent.some((value) => String(value).includes("Final words.")),
    );
    assert.equal(f.clock.pending, 0);
    assert.equal(f.finalizations.length, 1);
  } finally {
    await f.cleanup();
  }
});

Deno.test("client error without a close event still retires sockets, timers and lease", async () => {
  const f = await fixture("flux", { clientCloseEvent: false });
  f.client.error();
  await f.cleanup();
  assert.equal(f.provider.readyState, Socket.CLOSED);
  assert.equal(f.finalizations.length, 1);
  assert.equal(f.clock.pending, 0);
});

Deno.test("client cancellation during Blob conversion cannot forward late audio", async () => {
  const f = await fixture();
  try {
    let release!: (value: ArrayBuffer) => void;
    const blob = new Blob([new Uint8Array([1, 2])]);
    blob.arrayBuffer = () =>
      new Promise((resolve) => {
        release = resolve;
      });
    f.provider.open();
    f.client.message(blob);
    await Promise.resolve();
    f.client.close();
    release(new ArrayBuffer(2));
    await f.flush();
    await f.cleanup();
    assert.deepEqual(f.provider.sent, []);
    assert.deepEqual(f.finalizations, [0]);
  } finally {
    await f.cleanup();
  }
});

Deno.test("upgrade failure closes preconnect and settles the admitted lease", async () => {
  const f = await fixture("nova3", { upgradeFails: true });
  assert.equal(f.response.status, 400);
  assert.equal(f.provider.readyState, Socket.CLOSED);
  assert.deepEqual(f.finalizations, [0]);
  assert.equal(f.clock.pending, 0);
});

Deno.test("ordinary renewal closes both sockets once without a false outage", async () => {
  const f = await fixture("flux");
  f.provider.open();
  f.provider.message(JSON.stringify({ type: "Connected" }));
  f.clock.advance(110_000);
  await f.cleanup();
  assert.equal(f.client.closeCode, 1000);
  assert.equal(f.provider.closeCode, 1000);
  assert.equal(f.finalizations.length, 1);
  assert.equal(f.clock.pending, 0);
  assert.deepEqual(f.events.map((e) => e.status), ["ok"]);
});

Deno.test("Soniox drain timeout retires the fallback timer and the lease", async () => {
  const f = await fixture("soniox");
  f.provider.open();
  f.clock.advance(111_499);
  assert.equal(f.client.readyState, Socket.OPEN);
  f.clock.advance(1);
  await f.cleanup();
  assert.equal(f.finalizations.length, 1);
  assert.equal(f.clock.pending, 0);
});

Deno.test("a provider already closed during admission cannot pin the worker", async () => {
  const f = await fixture("soniox", { preopened: true, earlyClose: true });
  await f.cleanup();
  assert.equal(f.client.readyState, Socket.CLOSED);
  assert.equal(f.finalizations.length, 1);
  assert.equal(f.clock.pending, 0);
  assert.deepEqual(f.events.map((e) => e.status), ["error"]);
});

Deno.test("AssemblyAI remote capacity close backs off and records only one failure", async () => {
  const f = await fixture("assemblyai");
  f.provider.open();
  f.provider.remoteClose(1008);
  f.provider.error();
  await f.cleanup();
  assert.equal(f.blocked.length, 1);
  assert.equal(f.events.length, 1);
  assert.equal(f.finalizations.length, 1);
});

Deno.test("invalid client audio closes safely and cannot become billed audio", async () => {
  const f = await fixture();
  f.provider.open();
  f.client.message(new ArrayBuffer(3));
  await f.flush();
  await f.cleanup();
  assert.equal(f.client.closeCode, 4008);
  assert.deepEqual(f.provider.sent, []);
  assert.deepEqual(f.finalizations, [0]);
});

Deno.test("a throwing client send retires the provider callback and finalizes", async () => {
  const f = await fixture("flux");
  try {
    f.provider.open();
    f.client.send = () => {
      throw new Error("Transport closed during send");
    };
    assert.doesNotThrow(() =>
      f.provider.message(
        JSON.stringify({
          type: "TurnInfo",
          event: "Update",
          transcript: "hello",
        }),
      )
    );
    await f.cleanup();
    assert.equal(f.finalizations.length, 1);
    assert.equal(f.clock.pending, 0);
  } finally {
    await f.cleanup();
  }
});

Deno.test("Soniox sends its config before flushing buffered audio", async () => {
  const f = await fixture("soniox");
  try {
    const audio = new ArrayBuffer(2560);
    f.client.message(audio);
    await f.flush();
    f.provider.open();
    assert.equal(typeof f.provider.sent[0], "string");
    assert.equal(JSON.parse(String(f.provider.sent[0])).model, "stt-rt-v5");
    assert.equal(f.provider.sent[1], audio);
    assert.equal(f.provider.sent.length, 2);
  } finally {
    await f.cleanup();
  }
});

Deno.test("stalled health telemetry cannot retain the retired worker indefinitely", async () => {
  const f = await fixture("nova3", { healthPending: true });
  f.provider.open();
  let retired = false;
  const finished = f.cleanup().then(() => {
    retired = true;
  });
  await f.flush();
  f.clock.advance(5000);
  await f.flush();
  assert.equal(retired, true);
  await finished;
  assert.equal(f.finalizations.length, 1);
  assert.equal(f.clock.pending, 0);
});
