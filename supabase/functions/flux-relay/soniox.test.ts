import assert from "node:assert/strict";
import { endsSentence, sonioxConfig, sonioxIncidentCode, SonioxTurnTranslator } from "./soniox.ts";

type Frame = { type: string; event: string; transcript: string; confidence?: number };

function replay(lines: string[]): Frame[] {
  // Frozen clock: keepalives are covered by their own test.
  const translator = new SonioxTurnTranslator(() => 0);
  const frames: Frame[] = [];
  for (const line of lines) {
    const result = translator.translate(line);
    assert.equal(result.kind, "frames");
    if (result.kind === "frames") frames.push(...result.frames.map((f) => JSON.parse(f)));
  }
  return frames;
}

function recordedPauseSession() {
  // Real stt-rt-v5 responses for "What would you do if … [1.2s pause] … the
  // migration failed halfway through the weekend, and nobody on the team was
  // answering their phone?", captured 2026-09-27.
  const lines = Deno.readTextFileSync(new URL("./testdata-soniox-pause.jsonl", import.meta.url))
    .split("\n").filter(Boolean);
  const frames = replay(lines);
  const ends = frames.filter((f) => f.event === "EndOfTurn");
  assert.deepEqual(ends.map((f) => f.transcript), [
    "What would you do if— The migration failed halfway through the weekend, and nobody on the team was answering their phone?",
  ], "a hesitation mid-question must not split it into a fragment the app answers");
  const eager = frames.filter((f) => f.event === "EagerEndOfTurn");
  assert.deepEqual(eager.map((f) => f.transcript), ["What would you do if—"]);
  assert.ok(
    frames.findIndex((f) => f.event === "TurnResumed") > frames.findIndex((f) => f.event === "EagerEndOfTurn"),
    "speech after the hesitation withdraws the eager end",
  );
  for (const end of ends) {
    assert.ok(end.confidence !== undefined);
    assert.ok(end.confidence! > 0.5 && end.confidence! <= 1, "word confidence, not a default");
  }

  const starts = frames.filter((f) => f.event === "StartOfTurn");
  assert.equal(starts.length, 1, "one StartOfTurn per turn");
  assert.equal(frames[0].event, "StartOfTurn", "a turn opens before its first draft");

  const updates = frames.filter((f) => f.event === "Update");
  assert.ok(updates.length > 5, "drafts stream while the speaker talks");
  assert.equal(updates[0].transcript, "What", "sub-word tokens join without spaces");
  for (let i = 1; i < updates.length; i++) {
    assert.notEqual(updates[i].transcript, updates[i - 1].transcript, "unchanged drafts are not re-sent");
  }
  for (const frame of frames) {
    assert.ok(!frame.transcript.includes("<end>") && !frame.transcript.includes("<fin>"));
    assert.equal(frame.type, "TurnInfo");
  }
}

function draftsCombineFinalAndTail() {
  const frames = replay([
    JSON.stringify({ tokens: [{ text: "Tell", is_final: true, confidence: 0.9 }, { text: " me", is_final: false }] }),
    JSON.stringify({ tokens: [{ text: " me", is_final: true, confidence: 0.8 }, { text: " more", is_final: false }] }),
    JSON.stringify({ tokens: [{ text: " more.", is_final: true, confidence: 0.7 }, { text: "<end>", is_final: true }] }),
  ]);
  assert.deepEqual(frames.map((f) => [f.event, f.transcript]), [
    ["StartOfTurn", ""],
    ["Update", "Tell me"],
    ["Update", "Tell me more"],
    ["EndOfTurn", "Tell me more."],
  ]);
  assert.ok(Math.abs(frames[3].confidence! - 0.8) < 1e-9);
}

function unfinishedEndCommitsAfterTheHold() {
  let clock = 0;
  const translator = new SonioxTurnTranslator(() => clock);
  const events = (raw: string) => {
    const result = translator.translate(raw);
    return result.kind === "frames" ? result.frames.map((f) => JSON.parse(f)) : [];
  };
  const silent = JSON.stringify({ tokens: [] });
  events(JSON.stringify({ tokens: [{ text: "So what about", is_final: true, confidence: 0.9 }, { text: "<end>", is_final: true }] }));
  clock = 2_000;
  assert.deepEqual(events(silent), [], "still holding");
  clock = 2_600;
  const flushed = events(silent);
  assert.deepEqual(flushed.map((f) => [f.event, f.transcript]), [["EndOfTurn", "So what about"]],
    "a trailing-off speaker still gets their turn committed");

  // A punctuated ending is never held.
  clock = 5_000;
  const done = events(JSON.stringify({ tokens: [{ text: "Why?", is_final: true }, { text: "<end>", is_final: true }] }));
  assert.equal(done.at(-1).event, "EndOfTurn");
}

function sentenceEndings() {
  for (const text of ["Why?", "Done.", "Stop!", "He said “yes.”", "¿Qué?", "什么？"]) {
    assert.ok(endsSentence(text), text);
  }
  for (const text of ["What would you do if—", "and then,", "So...", "Well…", "the migration"]) {
    assert.ok(!endsSentence(text), text);
  }
}

function silenceOnlyEndIsIgnored() {
  assert.deepEqual(replay([JSON.stringify({ tokens: [{ text: "<end>", is_final: true }] })]), []);
  assert.deepEqual(replay([JSON.stringify({ tokens: [], final_audio_proc_ms: 0 })]), []);
  assert.deepEqual(replay(["not json"]), []);
}

function silentLanesStayAliveOnProviderResponses() {
  let clock = 0;
  const translator = new SonioxTurnTranslator(() => clock);
  const silent = JSON.stringify({ tokens: [], final_audio_proc_ms: 1000, total_audio_proc_ms: 1000 });
  const sent = (raw: string) => {
    const result = translator.translate(raw);
    return result.kind === "frames" ? result.frames.map((f) => JSON.parse(f).type) : [];
  };
  // Soniox answers about once a second during silence.
  const emitted: string[] = [];
  for (clock = 1000; clock <= 31_000; clock += 1000) emitted.push(...sent(silent));
  assert.equal(emitted.filter((t) => t === "KeepAlive").length, 6, "one keepalive per 5s of silence");

  // Real transcript frames reset the idle clock, so no keepalive follows them.
  clock = 40_000;
  assert.deepEqual(sent(JSON.stringify({ tokens: [{ text: "Hi", is_final: false }] })), ["TurnInfo", "TurnInfo"]);
  clock = 44_000;
  assert.deepEqual(sent(silent), []);
  clock = 45_000;
  assert.deepEqual(sent(silent), ["KeepAlive"]);
}

function refusalsSurfaceAsErrors() {
  const translator = new SonioxTurnTranslator();
  const result = translator.translate(JSON.stringify({
    tokens: [], error_code: 402, error_type: "organization_balance_exhausted",
    error_message: "Organization balance exhausted.",
  }));
  assert.deepEqual(result, {
    kind: "error",
    code: "PROVIDER_OUT_OF_CREDIT",
    providerCode: "organization_balance_exhausted",
    message: "Organization balance exhausted.",
  }, "an empty Soniox balance must page like an empty Deepgram account");
  assert.equal(sonioxIncidentCode("unauthenticated", 401), "PROVIDER_AUTH_FAILED");
  assert.equal(sonioxIncidentCode("project_monthly_budget_exhausted", 402), "PROVIDER_OUT_OF_CREDIT");
  assert.equal(sonioxIncidentCode("max_concurrent_streams_reached", 429), "PROVIDER_RATE_LIMITED");
  assert.equal(sonioxIncidentCode("service_unavailable", 503), "PROVIDER_UNAVAILABLE");
  assert.equal(sonioxIncidentCode("something_new", 503), "PROVIDER_UNAVAILABLE");
  assert.equal(sonioxIncidentCode("something_new", 400), "SONIOX_SOMETHING_NEW");
}

function configHintsOnlyRealLanguages() {
  const en = JSON.parse(sonioxConfig("k", "en-US"));
  assert.deepEqual(en.language_hints, ["en"]);
  assert.equal(en.audio_format, "pcm_s16le");
  assert.equal(en.sample_rate, 16000);
  assert.equal(en.enable_endpoint_detection, true);
  const supported = ["en", "es", "fr", "de", "ja", "zh", "hi", "pt", "ar", "ko",
    "it", "nl", "ru", "tr", "pl", "sv", "da", "no", "fi", "bn"];
  for (const language of ["auto", "multi", "", "not-a-language"]) {
    const config = JSON.parse(sonioxConfig("k", language));
    assert.deepEqual(config.language_hints, supported);
    assert.equal(config.language_hints_strict, undefined, "Language switching must remain enabled");
  }
  for (const language of supported) {
    const config = JSON.parse(sonioxConfig("k", language));
    assert.deepEqual(config.language_hints, [language]);
    assert.equal(config.language_hints_strict, true, "A picked language must not drift into another script");
  }
  assert.deepEqual(JSON.parse(sonioxConfig("k", " HI_in ")).language_hints, ["hi"]);
}

recordedPauseSession();
draftsCombineFinalAndTail();
unfinishedEndCommitsAfterTheHold();
sentenceEndings();
silenceOnlyEndIsIgnored();
silentLanesStayAliveOnProviderResponses();
refusalsSurfaceAsErrors();
configHintsOnlyRealLanguages();
console.log("soniox translator tests passed");

// Multi-voice final tokens must produce separately attributed turns; drafts never
// force attribution. Names are intentionally absent: the provider identifies voices.
{
  type VoiceFrame = Frame & { speaker_id?: string };
  const translator = new SonioxTurnTranslator(() => 0);
  const result = translator.translate(JSON.stringify({ tokens: [
    { text: "We agreed on the scope.", is_final: true, speaker: "1" },
    { text: " I will send the proposal Friday.", is_final: true, speaker: "2" },
    { text: "<end>", is_final: true },
  ] }));
  assert.equal(result.kind, "frames");
  if (result.kind === "frames") {
    const ends = result.frames.map(f => JSON.parse(f) as VoiceFrame).filter(f => f.event === "EndOfTurn");
    assert.deepEqual(ends.map(f => f.transcript), ["We agreed on the scope.", "I will send the proposal Friday."]);
    assert.ok(ends[0].speaker_id?.endsWith(":1"));
    assert.ok(ends[1].speaker_id?.endsWith(":2"));
    assert.notEqual(ends[0].speaker_id, ends[1].speaker_id);
    const second = new SonioxTurnTranslator(() => 0).translate(JSON.stringify({ tokens: [{ text: "Hello.", is_final: true, speaker: "1" }, { text: "<end>" }] }));
    if (second.kind === "frames") assert.notEqual(JSON.parse(second.frames.find(f => JSON.parse(f).event === "EndOfTurn")!).speaker_id, ends[0].speaker_id, "reconnect cannot silently reuse a person's identity");
  }
  assert.equal(JSON.parse(sonioxConfig("test", "en", true)).enable_speaker_diarization, true);
  assert.equal(JSON.parse(sonioxConfig("test", "en")).enable_speaker_diarization, false, "old clients keep their previous stream behavior");
}

// Leading punctuation carries no speaker. Spanish "¿Puedes…" arrived as an
// unlabelled "¿" then speaker-1 words, and "¿" was committed as its own turn.
{
  const result = new SonioxTurnTranslator(() => 0).translate(JSON.stringify({ tokens: [
    { text: "¿", is_final: true },
    { text: "Puedes hablarme de un proyecto?", is_final: true, speaker: "1" },
    { text: "<end>", is_final: true },
  ] }));
  assert.equal(result.kind, "frames");
  if (result.kind === "frames") {
    const ends = result.frames.map(f => JSON.parse(f) as Frame).filter(f => f.event === "EndOfTurn");
    assert.deepEqual(ends.map(f => f.transcript), ["¿Puedes hablarme de un proyecto?"]);
  }
}

Deno.test("Soniox carries keyterms as context terms, and nothing when there are none", () => {
  assert.deepEqual(JSON.parse(sonioxConfig("k", "en", false, ["Rayan", "Stripe"])).context, { terms: ["Rayan", "Stripe"] });
  assert.equal(JSON.parse(sonioxConfig("k", "en")).context, undefined);
});
