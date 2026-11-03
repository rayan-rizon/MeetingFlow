import { strict as assert } from "node:assert";
import { fixture, Socket } from "./session-fixture.ts";
import type { Engine } from "./flux-language.ts";

Deno.test("Nova successful upgrade and Results are healthy before normal client close", async () => {
  const f = await fixture();
  try {
    f.provider.open();
    f.provider.message(
      JSON.stringify({
        type: "Results",
        channel: { alternatives: [{ transcript: "Hello" }] },
      }),
    );
    assert.deepEqual(f.events.map((e) => e.status), ["ok"]);
    f.client.close();
    assert.deepEqual(f.events.map((e) => e.status), ["ok"]);
  } finally {
    await f.cleanup();
  }
});

Deno.test("Nova preconnected socket is healthy even on a silent lane", async () => {
  const f = await fixture("nova3", { preopened: true });
  try {
    assert.deepEqual(f.events.map((e) => e.status), ["ok"]);
  } finally {
    await f.cleanup();
  }
});

Deno.test("client cancellation before provider readiness is not a provider outage", async () => {
  const f = await fixture("soniox");
  try {
    f.client.close();
    assert.deepEqual(f.events, []);
  } finally {
    await f.cleanup();
  }
});

Deno.test("provider rejection still records exactly one failure", async () => {
  await rejection(
    "soniox",
    { error_code: 401, error_type: "unauthenticated" },
    "PROVIDER_AUTH_FAILED",
  );
});

Deno.test("slow authentication does not reject valid buffered startup audio", async () => {
  // Production: 8.3s auth + 3.5s admission, followed by a 9.6s PCM burst.
  const f = await fixture("nova3", { preopened: true, slowAuth: true });
  try {
    for (let i = 0; i < 120; i++) {
      f.client.onmessage?.(
        new MessageEvent("message", { data: new ArrayBuffer(2560) }),
      );
    }
    // Let the relay's serialized asynchronous frame chain drain.
    await new Promise((resolve) => setTimeout(resolve, 0));
    assert.equal(f.provider.sent.length, 120);
    assert.equal(f.client.readyState, Socket.OPEN);
  } finally {
    await f.cleanup();
  }
});

Deno.test("AssemblyAI Begin is the readiness proof and reaches the client as Connected", async () => {
  const f = await fixture("assemblyai");
  try {
    f.provider.open();
    f.provider.message(JSON.stringify({ type: "Begin", id: "session" }));
    assert.deepEqual(f.events.map((e) => e.status), ["ok"]);
    assert.ok(
      f.client.sent.some((frame) => String(frame).includes('"Connected"')),
    );
    f.provider.message(JSON.stringify({
      type: "Turn",
      turn_order: 0,
      turn_is_formatted: true,
      end_of_turn: false,
      transcript: "Hello",
    }));
    assert.ok(
      f.client.sent.some((frame) => String(frame).includes('"event":"Update"')),
    );
  } finally {
    await f.cleanup();
  }
});

Deno.test("AssemblyAI over its session limit records one rate-limit failure", async () => {
  await rejection("assemblyai", {
    error: "Unauthorized Connection: Too many concurrent sessions.",
  }, "PROVIDER_RATE_LIMITED");
});

async function rejection(engine: Engine, frame: object, expected: string) {
  const f = await fixture(engine);
  try {
    f.provider.open();
    f.provider.message(JSON.stringify(frame));
    await f.flush();
    assert.deepEqual(f.events.map((e) => [e.status, e.error_code]), [[
      "error",
      expected,
    ]]);
  } finally {
    await f.cleanup();
  }
}

Deno.test("Soniox authenticates on the connection and its config carries no key", async () => {
  const f = await fixture("soniox");
  try {
    f.provider.open();
    assert.deepEqual(f.provider.args[1], ["soniox-api-key", "test"]);
    const config = JSON.parse(String(f.provider.sent[0]));
    assert.equal(config.api_key, undefined);
    assert.equal(config.model, "stt-rt-v6");
  } finally {
    await f.cleanup();
  }
});
