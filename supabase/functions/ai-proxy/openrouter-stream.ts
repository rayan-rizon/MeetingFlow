import { reportedCostUSD } from "./openrouter-cost.ts";

export interface TokenCounts {
  tokensIn: number;
  tokensOut: number;
  /** USD OpenRouter billed for this request (`usage.cost`), when reported. */
  costUSD?: number;
}

/**
 * A stream that ended before OpenRouter's final usage chunk: the client closed
 * it (the user moved on, or a newer question superseded it), output moderation
 * stopped it, or the provider failed mid-answer. OpenRouter still bills what it
 * generated, so settlement looks the generation up by `generationId` rather
 * than charging the whole reservation. `outputText` is what had arrived, for
 * an estimate when the lookup cannot answer.
 */
export class IncompleteStreamError extends Error {
  constructor(
    readonly failure: Error,
    readonly generationId: string | undefined,
    readonly outputText: string,
    readonly closedByClient: boolean,
  ) {
    super(failure.message);
    this.name = "IncompleteStreamError";
  }
}

interface OpenRouterStreamOptions {
  /**
   * Returns an error when the segment may not be shown to the client. When
   * omitted, text is passed through the moment it arrives (no safety hold).
   */
  moderate?: (text: string) => Promise<Error | null>;
  /** Called once with the full answer after the stream finishes cleanly. */
  onComplete?: (text: string) => void;
  /** Called once, when the provider's first answer text arrives. */
  onFirstText?: () => void;
  /** Called once, when the first moderated segment is released to the client. */
  onFirstRelease?: () => void;
}

interface OpenRouterStreamResult {
  stream: ReadableStream<Uint8Array>;
  tokenCounts: Promise<TokenCounts>;
}

const encoder = new TextEncoder();
// The first release is the one the user waits on, so it goes out at the first
// clause once there is enough text to moderate meaningfully. Later releases
// follow sentences, with a size ceiling for prose that has no punctuation.
const FIRST_SEGMENT_MIN_CHARACTERS = 24;
const FIRST_SEGMENT_MAX_CHARACTERS = 160;
const MAX_SAFETY_SEGMENT_CHARACTERS = 400;
const STREAM_READ_IDLE_TIMEOUT_MS = 30_000;

function readWithDeadline<T>(read: Promise<T>, timeoutMs: number): Promise<T> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  const deadline = new Promise<never>((_, reject) => {
    timer = setTimeout(() => reject(new Error("OpenRouter stream read timed out")), timeoutMs);
  });
  return Promise.race([read, deadline]).finally(() => {
    if (timer !== undefined) clearTimeout(timer);
  });
}

function contentText(value: unknown): string {
  if (typeof value === "string") return value;
  if (!Array.isArray(value)) return "";
  return value.map((part) => {
    if (typeof part === "string") return part;
    if (part && typeof part === "object" && typeof (part as { text?: unknown }).text === "string") {
      return (part as { text: string }).text;
    }
    return "";
  }).join("");
}

function responseText(data: any): string {
  return contentText(data?.choices?.[0]?.delta?.content ?? data?.choices?.[0]?.message?.content);
}

function geminiCompatiblePayload(data: any): Record<string, unknown> {
  const text = responseText(data);
  const result: Record<string, unknown> = {
    candidates: text ? [{ content: { parts: [{ text }] } }] : [],
  };
  if (data?.usage) {
    result.usageMetadata = {
      promptTokenCount: data.usage.prompt_tokens ?? 0,
      candidatesTokenCount: data.usage.completion_tokens ?? 0,
      totalTokenCount: data.usage.total_tokens ?? 0,
    };
  }
  return result;
}

const SENTENCE_END = /[.!?][\]\)\"']*\s*$/;
const CLAUSE_END = /[.!?,;:\u2013\u2014][\]\)\"']*\s*$/;

export function isSafetyBoundary(text: string, isFirstSegment: boolean): boolean {
  if (isFirstSegment) {
    return text.length >= FIRST_SEGMENT_MAX_CHARACTERS
      || SENTENCE_END.test(text)
      || (text.length >= FIRST_SEGMENT_MIN_CHARACTERS && CLAUSE_END.test(text));
  }
  return text.length >= MAX_SAFETY_SEGMENT_CHARACTERS || SENTENCE_END.test(text);
}

/**
 * Converts OpenRouter SSE to the Gemini-shaped contract expected by the desktop.
 *
 * Without `moderate`, text passes through as it arrives. With it, output is
 * released in segments, and nothing is released before it passes moderation. Moderation is pipelined: each segment's check starts the moment
 * the segment closes, while the provider keeps streaming, and segments are
 * released strictly in order as their verdicts arrive. A segment therefore
 * waits one moderation round trip from when it was written, not the sum of
 * every check before it. Each check covers the whole answer so far, so a
 * segment is never judged without the text that led up to it.
 */
export function createModeratedOpenRouterSSEStream(
  upstream: ReadableStream<Uint8Array>,
  options: OpenRouterStreamOptions,
): OpenRouterStreamResult {
  let resolveCounts!: (counts: TokenCounts) => void;
  let rejectCounts!: (error: Error) => void;
  const tokenCounts = new Promise<TokenCounts>((resolve, reject) => {
    resolveCounts = resolve;
    rejectCounts = reject;
  });
  // Settlement awaits this; a caller that abandons the stream must not turn a
  // rejection nobody reads into an isolate-level unhandled rejection.
  tokenCounts.catch(() => undefined);

  let abandon: (reason: unknown) => void = () => undefined;
  const stream = new ReadableStream<Uint8Array>({
    cancel(reason) {
      abandon(reason);
    },
    start(controller) {
      void (async () => {
        let tokensIn = 0;
        let tokensOut = 0;
        let costUSD: number | undefined;
        let generationId: string | undefined;
        let closedByClient = false;
        let lineBuffer = "";
        const decoder = new TextDecoder();
        const reader = upstream.getReader();
        let answerSoFar = "";
        let pendingText = "";
        let pendingEvents: string[] = [];
        let segmentsQueued = 0;
        let released = false;
        let sawText = false;
        let failure: Error | null = null;
        let releaseChain: Promise<void> = Promise.resolve();
        const clientClosed = () => {
          closedByClient = true;
          fail(new Error("OpenRouter stream was closed by the client"));
        };
        abandon = clientClosed;

        const fail = (error: Error) => {
          if (failure) return;
          failure = error;
          void reader.cancel(error).catch(() => undefined);
        };

        const moderate = options.moderate;
        const queueSegment = () => {
          if (pendingEvents.length === 0) return;
          if (!moderate) {
            // Pass-through: nothing to wait for, release in arrival order.
            answerSoFar += pendingText;
            const events = pendingEvents.join("");
            const hasText = pendingText.trim().length > 0;
            pendingText = "";
            pendingEvents = [];
            try {
              if (hasText && !released) {
                released = true;
                options.onFirstRelease?.();
              }
              controller.enqueue(encoder.encode(events));
            } catch {
              clientClosed();
            }
            return;
          }
          answerSoFar += pendingText;
          const events = pendingEvents.join("");
          const verdict = pendingText.trim()
            ? moderate(answerSoFar).catch((error) =>
              error instanceof Error ? error : new Error("OpenRouter output moderation failed")
            )
            : Promise.resolve(null);
          pendingText = "";
          pendingEvents = [];
          segmentsQueued += 1;
          releaseChain = releaseChain.then(async () => {
            const error = await verdict;
            if (failure) return;
            if (error) {
              fail(error);
              return;
            }
            try {
              if (!released) {
                released = true;
                options.onFirstRelease?.();
              }
              controller.enqueue(encoder.encode(events));
            } catch {
              clientClosed();
            }
          });
        };

        let sawDone = false;

        const processLine = (line: string) => {
          if (!line.startsWith("data:")) return;
          const payloadText = line.slice("data:".length).trim();
          if (!payloadText) return;
          if (payloadText === "[DONE]") {
            sawDone = true;
            return;
          }
          let parsed: any;
          try {
            parsed = JSON.parse(payloadText);
          } catch {
            // Ignore malformed provider keepalive chunks, matching the legacy adapter.
            return;
          }
          if (typeof parsed?.id === "string" && !generationId) generationId = parsed.id;
          if (parsed?.error) throw new Error("OpenRouter returned an error");
          const text = responseText(parsed);
          if (parsed?.usage) {
            tokensIn = parsed.usage.prompt_tokens ?? tokensIn;
            tokensOut = parsed.usage.completion_tokens ?? tokensOut;
            costUSD = reportedCostUSD(parsed.usage) ?? costUSD;
          }
          pendingEvents.push(`data: ${JSON.stringify(geminiCompatiblePayload(parsed))}\n\n`);
          if (text && !sawText) {
            sawText = true;
            options.onFirstText?.();
          }
          pendingText += text;
          if (!moderate) {
            if (text) queueSegment();
          } else if (text && isSafetyBoundary(pendingText, segmentsQueued === 0)) {
            queueSegment();
          }
        };

        try {
          while (!sawDone && !failure) {
            const next = await readWithDeadline(reader.read(), STREAM_READ_IDLE_TIMEOUT_MS);
            if (next.done) break;
            lineBuffer += decoder.decode(next.value, { stream: true });
            const lines = lineBuffer.split(/\r?\n/);
            lineBuffer = lines.pop() ?? "";
            for (const line of lines) {
              processLine(line);
              if (sawDone) break;
            }
          }
          if (!sawDone && !failure) {
            lineBuffer += decoder.decode();
            if (lineBuffer) processLine(lineBuffer);
          }
          queueSegment();
          await releaseChain;
          if (failure) throw failure;
          controller.enqueue(encoder.encode("data: [DONE]\n\n"));
          options.onComplete?.(answerSoFar);
          resolveCounts(costUSD === undefined ? { tokensIn, tokensOut } : { tokensIn, tokensOut, costUSD });
          controller.close();
        } catch (error) {
          const streamFailure = failure ?? (error instanceof Error ? error : new Error("OpenRouter stream failed"));
          // Stops any segment still awaiting its verdict from writing to an
          // errored controller.
          failure = streamFailure;
          rejectCounts(new IncompleteStreamError(
            streamFailure, generationId, answerSoFar + pendingText, closedByClient,
          ));
          await reader.cancel(streamFailure).catch(() => undefined);
          controller.error(streamFailure);
        }
      })();
    },
  });

  return { stream, tokenCounts };
}
