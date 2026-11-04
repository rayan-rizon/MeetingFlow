import assert from "node:assert/strict";
import { endsSentence, sonioxConfig, sonioxIncidentCode, sonioxProtocols, SonioxTurnTranslator, SONIOX_LEASE_MODEL, UNFINISHED_HOLD_MS } from "./soniox.ts";

type Frame = { type: string; event: string; transcript: string; confidence?: number };

Deno.test("Soniox uses the released v6 model and records its actual model in the lease", () => {
  assert.equal(JSON.parse(sonioxConfig("en", true)).model, "stt-rt-v6");
  assert.equal(SONIOX_LEASE_MODEL, "soniox/stt-rt-v6");
});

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
  // A full stop after a word no sentence ends on is Soniox punctuating a fragment.
  for (const text of ["Tell me about your experience with.", "Walk me through the."]) {
    assert.ok(!endsSentence(text), text);
  }
  for (const text of ["I'd love to.", "I like that.", "What are you talking about?"]) {
    assert.ok(endsSentence(text), text);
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
  const en = JSON.parse(sonioxConfig("en-US"));
  assert.deepEqual(en.language_hints, ["en"]);
  assert.equal(en.audio_format, "pcm_s16le");
  assert.equal(en.sample_rate, 16000);
  assert.equal(en.enable_endpoint_detection, true);
  const supported = ["en", "es", "fr", "de", "ja", "zh", "hi", "pt", "ar", "ko",
    "it", "nl", "ru", "tr", "pl", "sv", "da", "no", "fi", "bn"];
  for (const language of ["auto", "multi", "", "not-a-language"]) {
    const config = JSON.parse(sonioxConfig(language));
    assert.deepEqual(config.language_hints, supported);
    assert.equal(config.language_hints_strict, undefined, "Language switching must remain enabled");
  }
  for (const language of supported) {
    const config = JSON.parse(sonioxConfig(language));
    assert.deepEqual(config.language_hints, [language]);
    assert.equal(config.language_hints_strict, true, "A picked language must not drift into another script");
  }
  assert.deepEqual(JSON.parse(sonioxConfig(" HI_in ")).language_hints, ["hi"]);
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
  assert.equal(JSON.parse(sonioxConfig("en", true)).enable_speaker_diarization, true);
  assert.equal(JSON.parse(sonioxConfig("en")).enable_speaker_diarization, false, "old clients keep their previous stream behavior");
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
  assert.deepEqual(JSON.parse(sonioxConfig("en", false, ["Rayan", "Stripe"])).context, { terms: ["Rayan", "Stripe"] });
  assert.equal(JSON.parse(sonioxConfig("en")).context, undefined);
});

Deno.test("Soniox EndOfTurn carries its words' start and end in seconds", () => {
  const token = (text: string, start: number, end: number) =>
    ({ text, start_ms: start, end_ms: end, is_final: true, confidence: 0.9 });
  const frames = replay([
    JSON.stringify({ tokens: [token("Recently", 4000, 4600), token("?", 4600, 4640), { text: "<end>", is_final: true }] }),
    JSON.stringify({ tokens: [token("The", 5300, 5400), token(" river?", 5400, 6000), { text: "<end>", is_final: true }] }),
  ]) as (Frame & { speech_start?: number; speech_end?: number })[];
  const ends = frames.filter((f) => f.event === "EndOfTurn");
  assert.deepEqual(ends.map((f) => [f.speech_start, f.speech_end]), [[4, 4.6], [5.3, 6]]);
});

function words(spec: [string, string, number][]) {
  // [text, speaker, start_ms]; each word lasts 300 ms.
  return JSON.stringify({ tokens: spec.map(([text, speaker, start]) =>
    ({ text, speaker, start_ms: start, end_ms: start + 300, is_final: true, confidence: 0.9 })) });
}

Deno.test("a one-word voice flicker inside a sentence stays in the turn", () => {
  const frames = replay([
    words([["Hi,", "1", 0], [" thanks", "2", 400], [" for", "1", 800], [" joining.", "1", 1100]]),
    JSON.stringify({ tokens: [{ text: "<end>", is_final: true }] }),
  ]) as (Frame & { speaker_id?: string })[];
  const ends = frames.filter((f) => f.event === "EndOfTurn");
  assert.deepEqual(ends.map((f) => f.transcript), ["Hi, thanks for joining."]);
  assert.match(ends[0].speaker_id ?? "", /:1$/);
});

Deno.test("a flicker at the end of a turn stays in it", () => {
  const frames = replay([
    words([["Can", "1", 0], [" you", "1", 300], [" hear", "1", 600], [" me?", "2", 900]]),
    JSON.stringify({ tokens: [{ text: "<end>", is_final: true }] }),
  ]);
  assert.deepEqual(frames.filter((f) => f.event === "EndOfTurn").map((f) => f.transcript), ["Can you hear me?"]);
});

Deno.test("a voice that holds for three words starts its own turn", () => {
  const frames = replay([
    words([["So", "1", 0], [" what", "1", 300], [" happened?", "1", 600],
      [" We", "2", 900], [" lost", "2", 1200], [" data.", "2", 1500]]),
    JSON.stringify({ tokens: [{ text: "<end>", is_final: true }] }),
  ]) as (Frame & { speaker_id?: string })[];
  const ends = frames.filter((f) => f.event === "EndOfTurn");
  assert.deepEqual(ends.map((f) => f.transcript), ["So what happened?", "We lost data."]);
  assert.match(ends[1].speaker_id ?? "", /:2$/);
});

Deno.test("an unfinished-sentence hold that lapses keeps the pending voice's words", () => {
  let now = 0;
  const translator = new SonioxTurnTranslator(() => now);
  translator.translate(words([["What", "1", 0], [" would", "1", 300], [" you", "2", 600]]));
  translator.translate(JSON.stringify({ tokens: [{ text: "<end>", is_final: true }] }));
  now = UNFINISHED_HOLD_MS + 1;
  const result = translator.translate(JSON.stringify({ tokens: [] }));
  assert.equal(result.kind, "frames");
  const ends = result.kind === "frames"
    ? result.frames.map((f) => JSON.parse(f)).filter((f) => f.event === "EndOfTurn") : [];
  assert.deepEqual(ends.map((f) => f.transcript), ["What would you"]);
});

Deno.test("sub-word tokens of a flicker are counted as words, not pieces", () => {
  const piece = (text: string, speaker: string, start: number) =>
    ({ text, speaker, start_ms: start, end_ms: start + 100, is_final: true });
  const frames = replay([
    JSON.stringify({ tokens: [piece("Hi", "1", 0), piece(",", "1", 100), piece(" th", "2", 300),
      piece("an", "2", 400), piece("ks", "2", 500), piece(" for", "1", 700), piece(" joining.", "1", 900)] }),
    JSON.stringify({ tokens: [{ text: "<end>", is_final: true }] }),
  ]);
  assert.deepEqual(frames.filter((f) => f.event === "EndOfTurn").map((f) => f.transcript), ["Hi, thanks for joining."]);
});

Deno.test("a short turn right after another keeps that turn's voice", () => {
  const end = JSON.stringify({ tokens: [{ text: "<end>", is_final: true }] });
  const frames = replay([
    words([["Hi.", "1", 540]]), end,
    words([["Thanks.", "2", 780]]), end,
    words([["Thanks", "1", 1080], [" for", "1", 1300], [" joining.", "1", 1400]]), end,
  ]) as (Frame & { speaker_id?: string })[];
  const ends = frames.filter((f) => f.event === "EndOfTurn");
  assert.deepEqual(ends.map((f) => f.transcript), ["Hi.", "Thanks.", "Thanks for joining."]);
  assert.equal(new Set(ends.map((f) => f.speaker_id)).size, 1, "one person, one voice");
});

Deno.test("another person who says three words after a short gap gets their own voice", () => {
  const end = JSON.stringify({ tokens: [{ text: "<end>", is_final: true }] });
  const frames = replay([
    words([["Can", "1", 0], [" you", "1", 300], [" hear", "1", 600], [" me?", "1", 900]]), end,
    words([["Yes,", "2", 1700], [" I", "2", 2000], [" can.", "2", 2300]]), end,
  ]) as (Frame & { speaker_id?: string })[];
  const ends = frames.filter((f) => f.event === "EndOfTurn");
  assert.deepEqual(ends.map((f) => f.transcript), ["Can you hear me?", "Yes, I can."]);
  assert.match(ends[1].speaker_id ?? "", /:2$/);
});

Deno.test("after a long pause a new voice starts at once", () => {
  const end = JSON.stringify({ tokens: [{ text: "<end>", is_final: true }] });
  const frames = replay([
    words([["Thanks.", "1", 0]]), end,
    words([["Sure.", "2", 5000]]), end,
  ]) as (Frame & { speaker_id?: string })[];
  const ends = frames.filter((f) => f.event === "EndOfTurn");
  assert.match(ends[1].speaker_id ?? "", /:2$/);
});

Deno.test("Soniox authenticates the connection, never the start message", () => {
  assert.deepEqual(sonioxProtocols("secret"), ["soniox-api-key", "secret"]);
  const config = JSON.parse(sonioxConfig("en"));
  assert.equal(config.api_key, undefined, "api_key in the config is refused from 2027-01-15");
  assert.ok(!sonioxConfig("en").includes("secret"));
});

Deno.test("Soniox finished commits the open turn once, even without a sentence end", () => {
  const translator = new SonioxTurnTranslator(() => 0);
  const result = translator.translate(JSON.stringify({ tokens: [
    { text: "and then we moved the", is_final: true },
    { text: " database", is_final: false },
  ] }));
  assert.equal(result.kind, "frames");
  const finished = translator.translate(JSON.stringify({
    tokens: [{ text: " database", is_final: true }],
    finished: true,
  }));
  assert.equal(finished.kind, "frames");
  if (finished.kind === "frames") {
    assert.equal(finished.finished, true);
    const ends = finished.frames.map((f) => JSON.parse(f)).filter((f) => f.event === "EndOfTurn");
    assert.deepEqual(ends.map((f) => f.transcript), ["and then we moved the database"]);
  }
  const again = translator.translate(JSON.stringify({ tokens: [], finished: true }));
  if (again.kind === "frames") {
    assert.equal(again.frames.filter((f) => JSON.parse(f).event === "EndOfTurn").length, 0);
  }
});
