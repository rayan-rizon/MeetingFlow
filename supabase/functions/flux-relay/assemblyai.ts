// AssemblyAI streaming STT, translated into the Flux `TurnInfo` frames the
// desktop clients already parse (the same trick as soniox.ts), so a lane on
// AssemblyAI reuses their drafts, end-of-turn commit and idle suspension.
//
// Protocol, measured against the v3 websocket on 2026-11-01:
// - The edge runtime's WebSocket cannot send headers ("Invalid protocol
//   value"), so the relay trades the API key for a one-minute temporary token
//   over HTTPS and connects with `?token=`. The key never reaches a client.
// - `Begin` confirms the session. Audio is binary pcm_s16le frames.
// - `Turn` carries the whole transcript of the turn so far, again in full on
//   every update; `end_of_turn: true` closes it. Pro turns are always formatted.
//   The English model also sends an empty closing turn, which is ignored.
// - With `format_turns` (English model) a turn closes twice for one
//   `turn_order`: unformatted first, then formatted (assemblyai.com/docs
//   /streaming/universal-streaming/message-sequence). Only the formatted one
//   ends the turn.
// - Word `start`/`end` are milliseconds on the stream clock on a closed turn.
// - Silence produces nothing, so `session_heartbeat` is on and any provider
//   frame can drive the keepalive the clients' receive watchdog needs.
// - Over the account's new-sessions-per-minute limit the server sends an
//   error and closes 1008; that limit is account-wide, not per user.

export const ASSEMBLYAI_URL = "wss://streaming.assemblyai.com/v3/ws";
export const ASSEMBLYAI_TOKEN_URL = "https://streaming.assemblyai.com/v3/token";

// A token is single-use for one session; it must outlive the connect and the
// session must outlive the relay's own lifetime cap (110s).
const TOKEN_EXPIRES_SECONDS = 60;
const TOKEN_MAX_SESSION_SECONDS = 130;

export async function fetchAssemblyAIToken(
  apiKey: string,
  fetcher: typeof fetch = fetch,
): Promise<string> {
  const url = new URL(ASSEMBLYAI_TOKEN_URL);
  url.searchParams.set("expires_in_seconds", String(TOKEN_EXPIRES_SECONDS));
  url.searchParams.set("max_session_duration_seconds", String(TOKEN_MAX_SESSION_SECONDS));
  const response = await fetcher(url, { headers: { Authorization: apiKey } });
  if (!response.ok) throw new Error(`AssemblyAI token request failed: ${response.status}`);
  const body = await response.json();
  if (typeof body?.token !== "string" || body.token === "") throw new Error("AssemblyAI token missing");
  return body.token;
}

// Lease models. The Pro model is the default; the English model is a third of
// the price and English only.
export const ASSEMBLYAI_PRO_MODEL = "universal-3-6-pro";
export const ASSEMBLYAI_ENGLISH_MODEL = "universal-streaming-english";
export const ASSEMBLYAI_PRO_LEASE_MODEL = `assemblyai/${ASSEMBLYAI_PRO_MODEL}`;
export const ASSEMBLYAI_ENGLISH_LEASE_MODEL = `assemblyai/${ASSEMBLYAI_ENGLISH_MODEL}`;

// Universal-3.6 Pro Realtime's documented languages
// (assemblyai.com/docs/streaming, checked 2026-11-01), restricted to the
// picker's. Bengali, Polish and Simplified Chinese are not on the list;
// Mandarin (`zh`) is, so Chinese is left to the provider rather than refused.
export const ASSEMBLYAI_PRO_LANGUAGES = [
  "en", "es", "fr", "de", "ja", "zh", "hi", "pt", "ar", "ko",
  "it", "nl", "ru", "tr", "sv", "da", "no", "fi",
] as const;

export function assemblyAISupportsLanguage(language: string): boolean {
  if (language.trim().toLowerCase() === "auto") return true;
  const base = language.trim().toLowerCase().split(/[-_]/)[0];
  return ASSEMBLYAI_PRO_LANGUAGES.some((code) => code === base);
}

export function assemblyAIModelFor(leaseModel: string): string {
  return leaseModel === ASSEMBLYAI_ENGLISH_LEASE_MODEL ? ASSEMBLYAI_ENGLISH_MODEL : ASSEMBLYAI_PRO_MODEL;
}

export function assemblyAIURL(
  leaseModel: string,
  language: string,
  diarization = false,
  keyterms: readonly string[] = [],
  token = "",
): string {
  const model = assemblyAIModelFor(leaseModel);
  const url = new URL(ASSEMBLYAI_URL);
  if (token) url.searchParams.set("token", token);
  url.searchParams.set("speech_model", model);
  url.searchParams.set("encoding", "pcm_s16le");
  url.searchParams.set("sample_rate", "16000");
  url.searchParams.set("session_heartbeat", "true");
  // Pro turns are always formatted; the English model's are not unless asked
  // (`format_turns` defaults to false). Unformatted, every turn came back
  // without a full stop or question mark, which question detection and the
  // unfinished-sentence join read.
  if (model === ASSEMBLYAI_ENGLISH_MODEL) url.searchParams.set("format_turns", "true");
  // Speaker labels cost latency on Pro (partials slipped from ~1.2s to ~3s in
  // the 2026-11-01 test), so they are asked for only when the client wants
  // diarization.
  if (diarization) url.searchParams.set("speaker_labels", "true");
  const base = language.trim().toLowerCase().split(/[-_]/)[0];
  if (model === ASSEMBLYAI_PRO_MODEL && assemblyAISupportsLanguage(base) && base !== "auto") {
    url.searchParams.set("language_codes", JSON.stringify([base]));
  }
  if (keyterms.length > 0) url.searchParams.set("keyterms_prompt", JSON.stringify([...keyterms]));
  return url.toString();
}

// Keepalive: see KEEPALIVE_AFTER_MS in soniox.ts.
export const KEEPALIVE_AFTER_MS = 5_000;
const KEEPALIVE_FRAME = JSON.stringify({ type: "KeepAlive" });

export type AssemblyAITranslation =
  | { kind: "frames"; frames: string[]; ready?: boolean }
  | { kind: "error"; code: string; providerCode: string; message: string };

// Provider errors folded into the incident codes the admin panel ranks.
export function assemblyAIIncidentCode(message: string): string {
  const text = message.toLowerCase();
  if (text.includes("too many") || text.includes("rate limit")) return "PROVIDER_RATE_LIMITED";
  if (text.includes("insufficient") || text.includes("balance") || text.includes("credit")) {
    return "PROVIDER_OUT_OF_CREDIT";
  }
  if (text.includes("unauthorized") || text.includes("invalid") || text.includes("api key")) {
    return "PROVIDER_AUTH_FAILED";
  }
  return "PROVIDER_UNAVAILABLE";
}

interface AssemblyAIWord {
  text?: unknown;
  start?: unknown;
  end?: unknown;
  confidence?: unknown;
}

// The English model's `transcript` carries only finalized words; a word still
// in flight lives in `words` alone. A one-word reply ("No.") shows no partial
// at all, so a close whose `transcript` is empty while `words` still holds the
// provider's own recognition would drop the whole reply. A close keeps those
// words; a partial does not, since its in-flight word may still change.
export function closingTranscript(message: Record<string, unknown>): string {
  const transcript = typeof message.transcript === "string" ? message.transcript.trim() : "";
  if (transcript || message.end_of_turn !== true || !Array.isArray(message.words)) return transcript;
  const fromWords = (message.words as AssemblyAIWord[])
    .map((w) => (typeof w.text === "string" ? w.text.trim() : ""))
    .filter((text) => text !== "")
    .join(" ");
  if (fromWords) console.log(`assemblyai close kept ${message.words.length} words its transcript left out`);
  return fromWords;
}

export class AssemblyAITurnTranslator {
  private turnOpen = false;
  private lastDraft = "";
  private turnIndex = 0;
  private lastEmittedAt: number;
  private readonly speakerNamespace = crypto.randomUUID();
  private speaker: string | null = null;
  // An unformatted close waiting for its formatted copy: committed as it is
  // if the next turn begins first, so a missing copy never loses the words.
  private unformattedClose: { order: unknown; transcript: string; message: Record<string, unknown> } | null = null;

  constructor(private readonly now: () => number = Date.now) {
    this.lastEmittedAt = now();
  }

  translate(raw: string): AssemblyAITranslation {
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

  private translateFrames(raw: string): AssemblyAITranslation {
    let message: Record<string, unknown>;
    try {
      message = JSON.parse(raw);
    } catch {
      return { kind: "frames", frames: [] };
    }
    const errorText = typeof message.error === "string"
      ? message.error
      : message.type === "Error" && typeof message.error_message === "string"
      ? message.error_message
      : null;
    if (errorText !== null) {
      return {
        kind: "error",
        code: assemblyAIIncidentCode(errorText),
        providerCode: String(message.error_code ?? message.type ?? "error"),
        message: errorText,
      };
    }
    if (message.type === "Begin") return { kind: "frames", frames: [], ready: true };
    if (message.type !== "Turn") return { kind: "frames", frames: [] };

    const transcript = closingTranscript(message);
    const frames: string[] = [];
    const pending = this.unformattedClose;
    if (pending && pending.order !== message.turn_order) {
      this.unformattedClose = null;
      this.endTurn(frames, pending.transcript, pending.message);
    }
    if (typeof message.speaker_label === "string" && /^[A-Za-z0-9]{1,8}$/.test(message.speaker_label)) {
      this.speaker = message.speaker_label;
    }
    if (message.end_of_turn === true && message.turn_is_formatted === false && transcript) {
      // Its formatted copy follows: show the words, end the turn on that.
      this.unformattedClose = { order: message.turn_order, transcript, message };
      this.pushDraft(frames, transcript);
      return { kind: "frames", frames };
    }
    if (message.end_of_turn === true) {
      // A formatted copy that came back empty keeps the words it formats.
      const copied = pending !== null && pending.order === message.turn_order ? pending : null;
      if (copied) this.unformattedClose = null;
      if (transcript || !copied) this.endTurn(frames, transcript, message);
      else this.endTurn(frames, copied.transcript, copied.message);
      return { kind: "frames", frames };
    }
    this.pushDraft(frames, transcript);
    return { kind: "frames", frames };
  }

  private pushDraft(frames: string[], transcript: string): void {
    if (!transcript || transcript === this.lastDraft) return;
    if (!this.turnOpen) {
      this.turnOpen = true;
      frames.push(this.frame("StartOfTurn", ""));
    }
    this.lastDraft = transcript;
    frames.push(this.frame("Update", transcript));
  }

  private endTurn(frames: string[], transcript: string, message: Record<string, unknown>): void {
    if (transcript) {
      if (!this.turnOpen) frames.push(this.frame("StartOfTurn", ""));
      frames.push(this.endOfTurnFrame(transcript, message));
      this.turnIndex += 1;
    }
    this.turnOpen = false;
    this.lastDraft = "";
    this.speaker = null;
  }

  private endOfTurnFrame(transcript: string, message: Record<string, unknown>): string {
    const words = Array.isArray(message.words) ? message.words as AssemblyAIWord[] : [];
    const confidences = words.map((w) => w.confidence).filter((c): c is number => typeof c === "number");
    const confidence = confidences.length
      ? confidences.reduce((sum, value) => sum + value, 0) / confidences.length
      : undefined;
    const frame = JSON.parse(this.frame("EndOfTurn", transcript, confidence));
    const first = words.find((w) => typeof w.start === "number");
    const last = [...words].reverse().find((w) => typeof w.end === "number");
    if (typeof first?.start === "number" && typeof last?.end === "number") {
      frame.speech_start = first.start / 1000;
      frame.speech_end = last.end / 1000;
    }
    return JSON.stringify(frame);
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
