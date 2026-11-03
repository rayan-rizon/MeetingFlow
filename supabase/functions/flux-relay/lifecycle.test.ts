import { strict as assert } from "node:assert";

// Exercise the real relay handler with only its external boundaries replaced.
// In particular, Nova sends Results (not Flux's Connected) before client close.
class Socket extends EventTarget {
  static CONNECTING = 0;
  static OPEN = 1;
  static CLOSING = 2;
  static CLOSED = 3;
  readyState = 0;
  bufferedAmount = 0;
  onopen: (() => void) | null = null;
  onmessage: ((event: MessageEvent) => void) | null = null;
  onclose: ((event: CloseEvent) => void) | null = null;
  onerror: (() => void) | null = null;
  sent: unknown[] = [];
  args: unknown[] = [];
  send(data: unknown) {
    this.sent.push(data);
  }
  open() {
    this.readyState = 1;
    this.onopen?.();
    this.dispatchEvent(new Event("open"));
  }
  message(data: string) {
    this.onmessage?.(new MessageEvent("message", { data }));
  }
  close(code = 1000) {
    if (this.readyState >= 2) return;
    this.readyState = 3;
    const event = new CloseEvent("close", { code });
    this.onclose?.(event);
    this.dispatchEvent(event);
  }
}

async function fixture(engine = "nova3", preopened = false, slowAuth = false) {
  let clock = 0;
  const events: { status: string; error_code: string | null }[] = [];
  const client = new Socket();
  let provider!: Socket;
  let handler!: (request: Request) => Promise<Response>;
  let lifecycle: Promise<void> | undefined;
  const runtime = globalThis as any;
  const originalRuntime = runtime.EdgeRuntime;
  runtime.EdgeRuntime = {
    waitUntil: (task: Promise<void>) => {
      lifecycle = task;
    },
  };
  runtime.__relayTest = {
    fetch: () => Promise.resolve(new Response(JSON.stringify({ token: "temp" }))),
    WebSocket: class extends Socket {
      constructor(..._args: unknown[]) {
        super();
        this.args = _args;
        provider = this;
        if (preopened) queueMicrotask(() => this.open());
      }
    },
    Date: class extends Date {
      static override now() {
        return clock;
      }
    },
    Deno: {
      env: { get: () => "test" },
      serve: (callback: typeof handler) => {
        handler = callback;
      },
      upgradeWebSocket: () => ({ socket: client, response: new Response() }),
    },
    createClient: () => ({
      auth: {
        getClaims: () => {
          if (slowAuth) clock += 8_300;
          return Promise.resolve({
            data: {
              claims: {
                sub: "11111111-1111-4111-8111-111111111111",
                role: "authenticated",
                exp: 4_102_444_800,
              },
            },
            error: null,
          });
        },
      },
      rpc: (name: string) => {
        if (slowAuth && name === "start_admitted_stream_usage_lease") clock += 3_500;
        return Promise.resolve({
          data: name === "start_admitted_stream_usage_lease"
            ? [{ refusal: null, allowed: true, lease_id: "lease" }]
            : null,
        });
      },
      from: () => ({
        insert: (event: typeof events[number]) => {
          events.push(event);
          return Promise.resolve({});
        },
      }),
    }),
  };
  const sourceURL = new URL("./index.ts", import.meta.url);
  const source = (await Deno.readTextFile(sourceURL))
    .replace(/^import "jsr:.*\n/m, "")
    .replace(/^import \{ createClient \} from .*\n/m, "")
    .replace(
      /from "(\.[^"]+)"/g,
      (_match, path) => `from "${new URL(path, sourceURL)}"`,
    );
  const file = await Deno.makeTempFile({ suffix: ".ts" });
  await Deno.writeTextFile(
    file,
    `const { Deno, WebSocket, createClient, Date, fetch } = (globalThis as any).__relayTest;\n${source}`,
  );
  await import(`file://${file}`);
  await Deno.remove(file);
  await handler(
    new Request(`https://relay.test?engine=${engine}`, {
      headers: { upgrade: "websocket", authorization: "Bearer test" },
    }),
  );
  client.open();
  return {
    events,
    client,
    get provider() {
      return provider;
    },
    async cleanup() {
      client.close();
      await lifecycle;
      runtime.EdgeRuntime = originalRuntime;
      delete runtime.__relayTest;
    },
  };
}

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
  const f = await fixture("nova3", true);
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
  const f = await fixture("soniox");
  try {
    f.provider.open();
    f.provider.message(
      JSON.stringify({ error_code: 401, error_type: "unauthenticated" }),
    );
    assert.deepEqual(f.events.map((e) => [e.status, e.error_code]), [[
      "error",
      "PROVIDER_AUTH_FAILED",
    ]]);
  } finally {
    await f.cleanup();
  }
});

Deno.test("slow authentication does not reject valid buffered startup audio", async () => {
  // Production: 8.3s auth + 3.5s admission, followed by a 9.6s PCM burst.
  const f = await fixture("nova3", true, true);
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
    assert.ok(f.client.sent.some((frame) => String(frame).includes('"Connected"')));
    f.provider.message(JSON.stringify({
      type: "Turn", turn_order: 0, turn_is_formatted: true, end_of_turn: false, transcript: "Hello",
    }));
    assert.ok(f.client.sent.some((frame) => String(frame).includes('"event":"Update"')));
  } finally {
    await f.cleanup();
  }
});

Deno.test("AssemblyAI over its session limit records one rate-limit failure", async () => {
  const f = await fixture("assemblyai");
  try {
    f.provider.open();
    f.provider.message(JSON.stringify({ error: "Unauthorized Connection: Too many concurrent sessions." }));
    assert.deepEqual(f.events.map((e) => [e.status, e.error_code]), [["error", "PROVIDER_RATE_LIMITED"]]);
  } finally {
    await f.cleanup();
  }
});

Deno.test("Soniox authenticates on the connection and its config carries no key", async () => {
  const f = await fixture("soniox");
  try {
    f.provider.open();
    assert.deepEqual(f.provider.args[1], ["soniox-api-key", "test"]);
    const config = JSON.parse(String(f.provider.sent[0]));
    assert.equal(config.api_key, undefined);
    assert.equal(config.model, "stt-rt-v5");
  } finally {
    await f.cleanup();
  }
});
