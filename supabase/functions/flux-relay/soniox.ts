// Soniox real-time STT, translated into the Flux `TurnInfo` frames the desktop
// clients already parse. Keeping the provider difference inside the relay means
// both clients reuse their Flux turn handling (drafts, end-of-turn commit,
// idle suspension, lane recycle) unchanged.
//
// Soniox protocol, as measured against stt-rt-v5 on 2026-09-27:
// - The key travels with the connection (the `soniox-api-key` subprotocol), not
//   in the config: the config's `api_key` is refused from 2027-01-15.
// - The first client message is a JSON config.
// - Each response carries only the tokens finalized since the previous
//   response, plus the full current non-final tail.
// - With endpoint detection on, a final `<end>` token marks the end of an
//   utterance. That is the turn boundary; there is no separate event.
// - Refusals (bad key, exhausted balance) arrive as `error_code` then close.
// - During silence it still answers about once a second, with no tokens.

export const SONIOX_URL = "wss://stt-rt.soniox.com/transcribe-websocket";
export const SONIOX_MODEL = "stt-rt-v5";
export const SONIOX_LEASE_MODEL = `soniox/${SONIOX_MODEL}`;

// Benchmarked at 500 and 1000: turn-end latency was indistinguishable (median
// ~0.7-0.8s after speech) and 1000 tolerates more hesitation mid-question.
const MAX_ENDPOINT_DELAY_MS = 1000;

// Match the desktop language pickers. Auto-detect sends every language as a
// soft hint so speakers can switch; without hints Hindi speech could be
// rendered in Urdu, outside the picker. A picked language is strict: as a soft
// hint, an English meeting got Bangla-accented English ("Hello, can you teach
// me…") back in Bengali script, which then failed mic-bleed matching against
// the English microphone lane and made the answer come back in Bangla. The
// settings tell users to choose Auto-detect when languages may change.
export const SUPPORTED_TRANSCRIPTION_LANGUAGES = [
  "en", "es", "fr", "de", "ja", "zh", "hi", "pt", "ar", "ko",
  "it", "nl", "ru", "tr", "pl", "sv", "da", "no", "fi", "bn",
] as const;

// Clients kill a socket that receives nothing for 30s (the desktop receive
// watchdog). Deepgram talks during silence; a Soniox lane that is only hearing
// silence produces no transcript frames at all, so a quiet microphone lane was
// torn down mid-meeting — taking the other lane's question with it. Forward a
// keepalive, driven by Soniox's own responses so a dead provider still starves
// the watchdog.
export const KEEPALIVE_AFTER_MS = 5_000;
const KEEPALIVE_FRAME = JSON.stringify({ type: "KeepAlive" });

// Soniox's endpoint is semantic and ignores `max_endpoint_delay_ms` for a
// mid-sentence hesitation: "What would you do if— [1.2s] the migration
// failed…" arrived as two utterances at every delay from 500 to 3000ms, and the
// app answered the fragment. An `<end>` whose text does not finish a sentence
// is therefore held, mirroring Flux: `EagerEndOfTurn` now (shown, never
// committed), then `TurnResumed` if speech continues, or `EndOfTurn` once the
// hold lapses. Punctuated endings commit immediately, so a normal question
// pays nothing. Measured live on 2026-09-27: 1.5s lapsed 0.4s before the
// speaker resumed, because the eager end lands ~0.3s into the pause.
export const UNFINISHED_HOLD_MS = 2_500;

// Soniox's speaker label flickers inside one person's sentence: "Hi, thanks
// for joining." came back v1 "Hi." / v2 "Thanks." / v1 "Thanks for joining.",
// and every flip ended a turn, so one sentence became three lines under two
// voices. A new voice now ends the turn only once it holds for this many words
// or this long; a flip back, or the end of the turn, keeps those words in it.
export const VOICE_CHANGE_MIN_WORDS = 3;
export const VOICE_CHANGE_MIN_MS = 1_000;
// The same holds across a turn boundary: Soniox ends a turn at a 0.2s pause,
// and the next word, 60 ms of audio, got the other voice ("Hi." v1 / "Thanks."
// v2). A turn that starts this soon after the last one starts in its voice,
// and a new voice must hold as above to take over.
export const VOICE_CARRY_MS = 1_500;
const SENTENCE_END = /[.?!。？！؟]["'”’)\]]*$/;

// English words a finished sentence does not end on (the shared core's
// DANGLING_LAST_WORDS). Soniox put a full stop on "Tell me about your
// experience with." at a long pause, and the fragment was committed at once.
const DANGLING_LAST_WORDS = new Set([
  "a", "an", "the", "and", "or", "but", "because", "if", "than", "with", "about", "from",
  "between", "into", "through", "my", "your", "our", "their", "his", "its",
]);

export function endsSentence(text: string): boolean {
  const trimmed = text.trim();
  if (!SENTENCE_END.test(trimmed) || /(\.\.\.|…)$/.test(trimmed)) return false;
  if (!/\.["'”’)\]]*$/.test(trimmed)) return true;
  const last = trimmed.replace(/[.\s"'”’)\]]+$/, "").split(/\s+/).pop()?.toLowerCase() ?? "";
  return !DANGLING_LAST_WORDS.has(last);
}

/** Soniox reads the key from the WebSocket protocols list: this name, then the key. */
export function sonioxProtocols(apiKey: string): string[] {
  return ["soniox-api-key", apiKey];
}

export function sonioxConfig(
  language: string,
  diarization = false,
  keyterms: readonly string[] = [],
): string {
  const config: Record<string, unknown> = {
    model: SONIOX_MODEL,
    audio_format: "pcm_s16le",
    sample_rate: 16_000,
    num_channels: 1,
    enable_endpoint_detection: true,
    enable_speaker_diarization: diarization,
    max_endpoint_delay_ms: MAX_ENDPOINT_DELAY_MS,
  };
  const base = language.trim().toLowerCase().split(/[-_]/)[0];
  if (SUPPORTED_TRANSCRIPTION_LANGUAGES.some((code) => code === base)) {
    config.language_hints = [base];
    config.language_hints_strict = true;
  } else {
    config.language_hints = [...SUPPORTED_TRANSCRIPTION_LANGUAGES];
  }
  if (keyterms.length > 0) config.context = { terms: [...keyterms] };
  return JSON.stringify(config);
}

interface SonioxToken {
  text?: unknown;
  is_final?: unknown;
  confidence?: unknown;
  speaker?: unknown;
  start_ms?: unknown;
  end_ms?: unknown;
}

export type SonioxTranslation =
  | { kind: "frames"; frames: string[]; finished?: boolean }
  | { kind: "error"; code: string; providerCode: string; message: string };

// Soniox error types, folded into the incident codes the admin panel already
// ranks (admin_provider_incidents): an exhausted balance must page as
// PROVIDER_OUT_OF_CREDIT exactly like an empty Deepgram account, not as a
// "low" generic failure nobody looks at.
const INCIDENT_CODES: Record<string, string> = {
  organization_balance_exhausted: "PROVIDER_OUT_OF_CREDIT",
  organization_monthly_budget_exhausted: "PROVIDER_OUT_OF_CREDIT",
  project_monthly_budget_exhausted: "PROVIDER_OUT_OF_CREDIT",
  unauthenticated: "PROVIDER_AUTH_FAILED",
  permission_denied: "PROVIDER_AUTH_FAILED",
  limit_exceeded: "PROVIDER_RATE_LIMITED",
  max_concurrent_streams_reached: "PROVIDER_RATE_LIMITED",
  service_unavailable: "PROVIDER_UNAVAILABLE",
  internal_error: "PROVIDER_UNAVAILABLE",
  request_timeout: "PROVIDER_UNAVAILABLE",
  model_not_available: "PROVIDER_UNAVAILABLE",
};

export function sonioxIncidentCode(errorType: string, status?: number): string {
  const mapped = INCIDENT_CODES[errorType];
  if (mapped) return mapped;
  if (status === 402) return "PROVIDER_OUT_OF_CREDIT";
  if (status === 401 || status === 403) return "PROVIDER_AUTH_FAILED";
  if (status === 429) return "PROVIDER_RATE_LIMITED";
  if (status !== undefined && status >= 500) return "PROVIDER_UNAVAILABLE";
  return `SONIOX_${errorType.toUpperCase()}`;
}

function speakerOf(token: SonioxToken): string | null {
  const raw = typeof token.speaker === "string" || typeof token.speaker === "number"
    ? String(token.speaker) : null;
  return raw && /^[0-9]{1,3}$/.test(raw) ? raw : null;
}

export class SonioxTurnTranslator {
  private finalText = "";
  private speaker: string | null = null;
  private readonly speakerNamespace = crypto.randomUUID();
  private confidences: number[] = [];
  private lastDraft = "";
  private turnOpen = false;
  private turnIndex = 0;
  private lastEmittedAt: number;
  private heldSince: number | null = null;
  // Stream audio time of the turn's first and last final word, sent on
  // EndOfTurn so the app can measure the pause between turns on the
  // provider's clock, which a lagging lane does not skew. Not Flux's
  // `audio_window_*`: those windows include the silence and always abut.
  private audioStartMs: number | null = null;
  private audioEndMs: number | null = null;
  // Final tokens in another voice that has not yet held long enough to be a
  // new speaker (see VOICE_CHANGE_MIN_WORDS).
  private otherVoice: SonioxToken[] = [];
  // Voice and last word of the previous turn, for VOICE_CARRY_MS.
  private lastVoice: { speaker: string | null; endMs: number } | null = null;

  constructor(private readonly now: () => number = Date.now) {
    this.lastEmittedAt = now();
  }

  translate(raw: string): SonioxTranslation {
    const result = this.translateFrames(raw);
    if (result.kind !== "frames") return result;
    const now = this.now();
    if (result.frames.length > 0) {
      this.lastEmittedAt = now;
    } else if (now - this.lastEmittedAt >= KEEPALIVE_AFTER_MS) {
      this.lastEmittedAt = now;
      result.frames.push(KEEPALIVE_FRAME);
    }
    return result;
  }

  private translateFrames(raw: string): SonioxTranslation {
    let response: Record<string, unknown>;
    try {
      response = JSON.parse(raw);
    } catch {
      return { kind: "frames", frames: [] };
    }
    if (response.error_code !== undefined && response.error_code !== null) {
      const providerCode = String(response.error_type ?? response.error_code);
      const status = Number(response.error_code);
      return {
        kind: "error",
        code: sonioxIncidentCode(providerCode, Number.isFinite(status) ? status : undefined),
        providerCode,
        message: String(response.error_message ?? "Soniox error"),
      };
    }

    const frames: string[] = [];
    const tokens = Array.isArray(response.tokens)
      ? response.tokens as SonioxToken[]
      : [];
    let tail = "";
    for (const token of tokens) {
      const text = typeof token.text === "string" ? token.text : "";
      if (text === "<end>") {
        // Anything non-final before `<end>` is already final by now.
        tail = "";
        // Another voice that never held is a flicker: keep its words here.
        this.keepOtherVoice();
        const finished = this.finalText.trim();
        if (!finished || endsSentence(finished)) {
          this.endTurn(frames);
        } else if (this.heldSince === null) {
          this.heldSince = this.now();
          frames.push(this.frame("EagerEndOfTurn", finished));
        }
        continue;
      }
      // `<fin>` answers a manual finalize request; it carries no speech.
      if (!text || text === "<fin>") continue;
      if (this.heldSince !== null && text.trim()) {
        this.heldSince = null;
        frames.push(this.frame("TurnResumed", ""));
      }
      if (token.is_final === true) {
        const nextSpeaker = speakerOf(token);
        const isWord = /[\p{L}\p{N}]/u.test(text);
        if (this.otherVoice.length > 0) {
          if (isWord && nextSpeaker === this.speaker) {
            this.keepOtherVoice();
          } else {
            this.otherVoice.push(token);
            if (this.otherVoiceHeld()) this.switchVoice(frames);
            continue;
          }
        } else if (isWord && nextSpeaker !== this.speaker) {
          // Split stable tokens at a voice change; never assign a whole
          // multi-voice utterance to the first/last voice. Punctuation may omit
          // its speaker, so a turn holding only punctuation has no voice yet:
          // the first word gives it one rather than ending it. Spanish
          // "¿Puedes…" arrived as an unlabelled "¿" and was committed as a turn
          // of its own.
          if (/[\p{L}\p{N}]/u.test(this.finalText)) {
            this.otherVoice.push(token);
            if (this.otherVoiceHeld()) this.switchVoice(frames);
            continue;
          }
          if (this.continuesLastVoice(token, nextSpeaker)) {
            this.speaker = this.lastVoice!.speaker;
            this.otherVoice.push(token);
            if (this.otherVoiceHeld()) this.switchVoice(frames);
            continue;
          }
          this.speaker = nextSpeaker;
        }
        this.append(token);
      } else {
        tail += text;
      }
    }

    const draft = (this.finalText + this.otherVoice.map((t) => t.text).join("") + tail).trim();
    if (draft && draft !== this.lastDraft) {
      if (!this.turnOpen) {
        this.turnOpen = true;
        frames.push(this.frame("StartOfTurn", ""));
      }
      this.lastDraft = draft;
      frames.push(this.frame("Update", draft));
    }
    // Soniox answers about once a second even in silence, so the hold lapses
    // within a second of its deadline without a timer of its own.
    if (
      this.heldSince !== null &&
      this.now() - this.heldSince >= UNFINISHED_HOLD_MS
    ) {
      this.endTurn(frames);
    }
    // The stream is over (the relay sent the empty end-of-stream frame): what
    // Soniox finalized for the open turn is all there will be, so commit it.
    if (response.finished === true) {
      this.endTurn(frames);
      return { kind: "frames", frames, finished: true };
    }
    return { kind: "frames", frames };
  }

  private append(token: SonioxToken): void {
    const text = typeof token.text === "string" ? token.text : "";
    this.finalText += text;
    if (/[\p{L}\p{N}]/u.test(text)) {
      if (typeof token.start_ms === "number") this.audioStartMs ??= token.start_ms;
      if (typeof token.end_ms === "number") this.audioEndMs = token.end_ms;
    }
    if (typeof token.confidence === "number") {
      this.confidences.push(token.confidence);
    }
  }

  private continuesLastVoice(token: SonioxToken, speaker: string | null): boolean {
    const last = this.lastVoice;
    return last !== null && last.speaker !== null && speaker !== last.speaker
      && typeof token.start_ms === "number" && token.start_ms - last.endMs <= VOICE_CARRY_MS;
  }

  private otherVoiceHeld(): boolean {
    // Tokens are sub-word pieces ("Wh", "at"), so count words in the text.
    const text = this.otherVoice.map((t) => typeof t.text === "string" ? t.text : "").join("");
    const wordCount = text.trim().split(/\s+/).filter((w) => /[\p{L}\p{N}]/u.test(w)).length;
    if (wordCount >= VOICE_CHANGE_MIN_WORDS) return true;
    const timed = this.otherVoice.filter((t) => typeof t.text === "string" && /[\p{L}\p{N}]/u.test(t.text));
    const start = timed[0]?.start_ms;
    const end = timed.at(-1)?.end_ms;
    return typeof start === "number" && typeof end === "number" && end - start >= VOICE_CHANGE_MIN_MS;
  }

  /** The other voice was a flicker: its words stay in this turn and voice. */
  private keepOtherVoice(): void {
    for (const token of this.otherVoice.splice(0)) this.append(token);
  }

  /** The other voice held: this turn ends, and its words start the next one. */
  private switchVoice(frames: string[]): void {
    const pending = this.otherVoice.splice(0);
    this.endTurn(frames);
    this.speaker = speakerOf(pending.find((t) => typeof t.text === "string" && /[\p{L}\p{N}]/u.test(t.text)) ?? {});
    for (const token of pending) this.append(token);
  }

  private endTurn(frames: string[]): void {
    this.keepOtherVoice();
    const text = this.finalText.trim();
    if (text) {
      if (!this.turnOpen) frames.push(this.frame("StartOfTurn", ""));
      const confidence = this.confidences.length
        ? this.confidences.reduce((sum, value) => sum + value, 0) /
          this.confidences.length
        : undefined;
      const frame = JSON.parse(this.frame("EndOfTurn", text, confidence));
      if (this.audioStartMs !== null && this.audioEndMs !== null) {
        frame.speech_start = this.audioStartMs / 1000;
        frame.speech_end = this.audioEndMs / 1000;
      }
      frames.push(JSON.stringify(frame));
      this.turnIndex += 1;
      if (this.audioEndMs !== null) this.lastVoice = { speaker: this.speaker, endMs: this.audioEndMs };
    }
    this.finalText = "";
    this.speaker = null;
    this.confidences = [];
    this.lastDraft = "";
    this.turnOpen = false;
    this.heldSince = null;
    this.audioStartMs = null;
    this.audioEndMs = null;
    this.otherVoice = [];
  }

  private frame(event: string, transcript: string, confidence?: number): string {
    const frame: Record<string, unknown> = {
      type: "TurnInfo",
      event,
      turn_index: this.turnIndex,
      transcript,
    };
    if (confidence !== undefined) frame.confidence = confidence;
    if (this.speaker !== null) frame.speaker_id = `${this.speakerNamespace}:${this.speaker}`;
    return JSON.stringify(frame);
  }
}
