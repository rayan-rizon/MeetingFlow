import { assertEquals, assertStringIncludes } from "jsr:@std/assert";
import {
  assemblyAIIncidentCode,
  fetchAssemblyAIToken,
  AssemblyAITurnTranslator,
  assemblyAIURL,
  ASSEMBLYAI_ENGLISH_LEASE_MODEL,
  ASSEMBLYAI_PRO_LEASE_MODEL,
  assemblyAISupportsLanguage,
  KEEPALIVE_AFTER_MS,
} from "./assemblyai.ts";

const turn = (fields: Record<string, unknown>) =>
  JSON.stringify({ type: "Turn", turn_order: 0, turn_is_formatted: true, ...fields });
const frames = (t: AssemblyAITurnTranslator, raw: string) => {
  const r = t.translate(raw);
  if (r.kind !== "frames") throw new Error("unexpected error");
  return r.frames.map((f) => JSON.parse(f));
};

Deno.test("partials open a turn once, then update only when the text changes", () => {
  const t = new AssemblyAITurnTranslator();
  assertEquals(frames(t, turn({ end_of_turn: false, transcript: "Tell me" })).map((f) => f.event), ["StartOfTurn", "Update"]);
  assertEquals(frames(t, turn({ end_of_turn: false, transcript: "Tell me" })).length, 0);
  assertEquals(frames(t, turn({ end_of_turn: false, transcript: "Tell me about" })).map((f) => f.event), ["Update"]);
});

Deno.test("a closed turn ends with the words and their stream-clock timing", () => {
  const t = new AssemblyAITurnTranslator();
  frames(t, turn({ end_of_turn: false, transcript: "Hello there" }));
  const [end] = frames(t, turn({
    end_of_turn: true,
    transcript: "Hello there.",
    words: [{ text: "Hello", start: 823, end: 936, confidence: 0.9 }, { text: "there", start: 950, end: 1114, confidence: 0.7 }],
  }));
  assertEquals(end.event, "EndOfTurn");
  assertEquals(end.transcript, "Hello there.");
  assertEquals(end.speech_start, 0.823);
  assertEquals(end.speech_end, 1.114);
  assertEquals(Math.round(end.confidence * 10), 8);
});

Deno.test("a turn that closes without a partial still opens and ends", () => {
  const t = new AssemblyAITurnTranslator();
  assertEquals(frames(t, turn({ end_of_turn: true, transcript: "Yes." })).map((f) => f.event), ["StartOfTurn", "EndOfTurn"]);
});

Deno.test("the empty closing turn the English model sends is ignored", () => {
  const t = new AssemblyAITurnTranslator();
  assertEquals(frames(t, turn({ end_of_turn: true, transcript: "", words: [] })).length, 0);
});

Deno.test("turn indexes advance only on a real turn", () => {
  const t = new AssemblyAITurnTranslator();
  frames(t, turn({ end_of_turn: true, transcript: "One." }));
  const [, end] = frames(t, turn({ end_of_turn: true, transcript: "Two." }));
  assertEquals(end.turn_index, 1);
});

Deno.test("speaker labels become namespaced speaker ids", () => {
  const t = new AssemblyAITurnTranslator();
  const [, end] = frames(t, turn({ end_of_turn: true, transcript: "Hi.", speaker_label: "A" }));
  assertStringIncludes(end.speaker_id, ":A");
});

Deno.test("heartbeats and Begin produce a keepalive only after the quiet period", () => {
  let now = 0;
  const t = new AssemblyAITurnTranslator(() => now);
  assertEquals(frames(t, JSON.stringify({ type: "Heartbeat" })).length, 0);
  now = KEEPALIVE_AFTER_MS;
  assertEquals(frames(t, JSON.stringify({ type: "Heartbeat" })), [{ type: "KeepAlive" }]);
});

Deno.test("the over-limit error is a rate-limit incident", () => {
  const t = new AssemblyAITurnTranslator();
  const r = t.translate(JSON.stringify({ error: "Unauthorized Connection: Too many concurrent sessions." }));
  assertEquals(r.kind, "error");
  if (r.kind === "error") assertEquals(r.code, "PROVIDER_RATE_LIMITED");
  assertEquals(assemblyAIIncidentCode("Insufficient funds"), "PROVIDER_OUT_OF_CREDIT");
  assertEquals(assemblyAIIncidentCode("Invalid API key"), "PROVIDER_AUTH_FAILED");
});

Deno.test("the connection URL picks the model, the language and optional extras", () => {
  const pro = new URL(assemblyAIURL(ASSEMBLYAI_PRO_LEASE_MODEL, "es-MX", true, ["Kubernetes"]));
  assertEquals(pro.searchParams.get("speech_model"), "universal-3-6-pro");
  assertEquals(pro.searchParams.get("language_codes"), '["es"]');
  assertEquals(pro.searchParams.get("speaker_labels"), "true");
  assertEquals(pro.searchParams.get("keyterms_prompt"), '["Kubernetes"]');
  assertEquals(pro.searchParams.get("session_heartbeat"), "true");
  const english = new URL(assemblyAIURL(ASSEMBLYAI_ENGLISH_LEASE_MODEL, "en"));
  assertEquals(english.searchParams.get("speech_model"), "universal-streaming-english");
  assertEquals(english.searchParams.get("language_codes"), null);
  assertEquals(english.searchParams.get("speaker_labels"), null);
  assertEquals(new URL(assemblyAIURL(ASSEMBLYAI_PRO_LEASE_MODEL, "auto")).searchParams.get("language_codes"), null);
});

Deno.test("Pro covers the picker languages the provider documents, not Bengali or Polish", () => {
  for (const code of ["en", "hi", "ja", "zh", "tr", "fi", "pt-BR", "auto"]) assertEquals(assemblyAISupportsLanguage(code), true);
  for (const code of ["bn", "pl"]) assertEquals(assemblyAISupportsLanguage(code), false);
});

Deno.test("Begin marks the session ready and sends nothing to the client", () => {
  const r = new AssemblyAITurnTranslator().translate(JSON.stringify({ type: "Begin", id: "x" }));
  assertEquals(r.kind, "frames");
  if (r.kind === "frames") {
    assertEquals(r.ready, true);
    assertEquals(r.frames.length, 0);
  }
});

Deno.test("the temporary token is requested with the key in a header and returned", async () => {
  let seen: { url: string; auth: string | null } | null = null;
  const fetcher = ((input: URL | string, init?: RequestInit) => {
    seen = { url: String(input), auth: new Headers(init?.headers).get("authorization") };
    return Promise.resolve(new Response(JSON.stringify({ token: "temp" })));
  }) as typeof fetch;
  assertEquals(await fetchAssemblyAIToken("key", fetcher), "temp");
  assertEquals(seen!.auth, "key");
  assertStringIncludes(seen!.url, "expires_in_seconds=60");
  assertStringIncludes(seen!.url, "max_session_duration_seconds=130");
  const url = new URL(assemblyAIURL(ASSEMBLYAI_PRO_LEASE_MODEL, "en", false, [], "temp"));
  assertEquals(url.searchParams.get("token"), "temp");
});

Deno.test("a refused token request throws instead of returning a blank token", async () => {
  const fetcher = (() => Promise.resolve(new Response("no", { status: 401 }))) as typeof fetch;
  let failed = false;
  try { await fetchAssemblyAIToken("bad", fetcher); } catch { failed = true; }
  assertEquals(failed, true);
});
