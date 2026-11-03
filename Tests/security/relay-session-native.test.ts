import { strict as assert } from "node:assert";
import { RelaySession } from "../../supabase/functions/flux-relay/relay-session.ts";
import { createRelayProvider } from "../../supabase/functions/flux-relay/relay-provider.ts";
import type { Engine } from "../../supabase/functions/flux-relay/flux-language.ts";
import { MeteredLease } from "../../supabase/functions/_shared/metered-call.ts";

interface Scenario {
  engine: Engine;
  model: string;
  ready?: object;
  configReady?: object;
  reply: object;
  finalType: string;
}
const scenarios: Scenario[] = [
  {
    engine: "nova3",
    model: "nova-3",
    reply: {
      type: "Results",
      channel: { alternatives: [{ transcript: "Native relay verified." }] },
    },
    finalType: "Results",
  },
  {
    engine: "flux",
    model: "flux-general-en",
    ready: { type: "Connected" },
    reply: {
      type: "TurnInfo",
      event: "EndOfTurn",
      transcript: "Native relay verified.",
    },
    finalType: "EndOfTurn",
  },
  {
    engine: "soniox",
    model: "soniox/stt-rt-v6",
    configReady: { tokens: [] },
    reply: {
      tokens: [{
        text: "Native relay verified.",
        is_final: true,
        confidence: 0.99,
      }, { text: "<end>", is_final: true }],
    },
    finalType: "EndOfTurn",
  },
  {
    engine: "assemblyai",
    model: "assemblyai/universal-3-6-pro",
    ready: { type: "Begin", id: "native" },
    reply: {
      type: "Turn",
      turn_order: 0,
      transcript: "Native relay verified.",
      end_of_turn: true,
      turn_is_formatted: true,
    },
    finalType: "EndOfTurn",
  },
  {
    engine: "assemblyai-english",
    model: "assemblyai/universal-streaming-english",
    ready: { type: "Begin", id: "native" },
    reply: {
      type: "Turn",
      turn_order: 0,
      transcript: "Native relay verified.",
      end_of_turn: true,
      turn_is_formatted: true,
    },
    finalType: "EndOfTurn",
  },
];
for (const scenario of scenarios) {
  Deno.test(`native ${scenario.engine} WebSockets preserve PCM, readiness and final delivery`, async () => {
    const audio: number[][] = [];
    const configs: object[] = [];
    const providerSockets: WebSocket[] = [];
    const work: Promise<void>[] = [];
    const settled: number[] = [];
    const frames: {
      type: string;
      source?: string;
      event?: string;
      transcript?: string;
    }[] = [];
    const upstream = Deno.serve(
      { hostname: "127.0.0.1", port: 0, onListen() {} },
      (request) => {
        const { socket, response } = Deno.upgradeWebSocket(request);
        providerSockets.push(socket);
        socket.onopen = () => {
          if (scenario.ready) socket.send(JSON.stringify(scenario.ready));
        };
        socket.onmessage = (event) => {
          if (typeof event.data === "string") {
            configs.push(JSON.parse(event.data));
            if (scenario.configReady) {
              socket.send(JSON.stringify(scenario.configReady));
            }
            return;
          }
          audio.push([...new Uint8Array(event.data)]);
          socket.send(JSON.stringify(scenario.reply));
        };
        return response;
      },
    );
    const db = {
      rpc: (name: string, args: Record<string, unknown>) => {
        if (name === "finalize_deepgram_stream_usage_lease") {
          settled.push(
            args.p_audio_seconds as number,
          );
        }
        return Promise.resolve({
          data: [{ allowed: true, lease_id: "native-lease" }],
          error: null,
        });
      },
    };
    const relay = Deno.serve(
      { hostname: "127.0.0.1", port: 0, onListen() {} },
      (request) => {
        const provider = createRelayProvider({
          engine: scenario.engine,
          model: scenario.model,
          language: "en",
          lane: "microphone",
          diarization: false,
          keyterms: [],
          assemblyAIToken: "",
          keys: { deepgram: "test", soniox: "" },
        }, {
          open: () => new WebSocket(`ws://127.0.0.1:${upstream.addr.port}`),
          blockAssemblyAI() {},
        });
        const session = new RelaySession({
          engine: scenario.engine,
          model: scenario.model,
          lane: "microphone",
          startedAt: Date.now(),
        }, {
          provider,
          upgrade: (req) => Deno.upgradeWebSocket(req, { idleTimeout: 0 }),
          recordHealth: () => Promise.resolve(),
          mark() {},
          waitUntil: (task) => work.push(task),
        });
        return session.run(request, async () => {
          const started = await MeteredLease.start(db, {
            userId: "user",
            model: scenario.model,
            lane: "microphone",
            deviceId: "test",
          }, scenario.engine);
          assert.equal(started.kind, "granted");
          if (started.kind !== "granted") {
            throw new Error("Local lease refused");
          }
          return started.lease;
        });
      },
    );
    const client = new WebSocket(`ws://127.0.0.1:${relay.addr.port}`);
    let timer: ReturnType<typeof setTimeout> | undefined;
    try {
      await new Promise<void>((resolve, reject) => {
        timer = setTimeout(
          () =>
            reject(new Error("Native relay did not finish in five seconds")),
          5000,
        );
        client.onerror = () => reject(new Error("Native relay socket failed"));
        client.onmessage = (event) => {
          const frame = JSON.parse(event.data);
          frames.push(frame);
          if (frame.source === "relay") {
            client.send(new Uint8Array([1, 0, 2, 0, 3, 0, 4, 0]));
          }
          if ((frame.event ?? frame.type) === scenario.finalType) {
            client.close();
            resolve();
          }
        };
      });
      await Promise.all(work);
      assert.deepEqual(audio, [[1, 0, 2, 0, 3, 0, 4, 0]]);
      assert.equal(frames[0].type, "Connected");
      assert.equal(frames[0].source, "relay");
      assert.equal(
        frames.filter((frame) =>
          (frame.event ?? frame.type) === scenario.finalType
        ).length,
        1,
      );
      assert.ok(
        frames.some((frame) =>
          JSON.stringify(frame).includes("Native relay verified.")
        ),
      );
      if (scenario.engine === "soniox") assert.equal(configs.length, 1);
      assert.deepEqual(settled, [8 / 32_000]);
    } finally {
      clearTimeout(timer);
      if (client.readyState < 2) client.close();
      for (const socket of providerSockets) {
        if (socket.readyState < 2) socket.close();
      }
      await Promise.all(work);
      await relay.shutdown();
      await upstream.shutdown();
    }
  });
}
