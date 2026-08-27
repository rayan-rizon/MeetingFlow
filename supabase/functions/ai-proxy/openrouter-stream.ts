export interface TokenCounts {
  tokensIn: number;
  tokensOut: number;
}

interface OpenRouterStreamOptions {
  /** Returns an error when the segment may not be shown to the client. */
  moderate: (text: string) => Promise<Error | null>;
}

interface OpenRouterStreamResult {
  stream: ReadableStream<Uint8Array>;
  tokenCounts: Promise<TokenCounts>;
}

const encoder = new TextEncoder();
// Keep output bounded for moderation without pausing at each sentence.
const MAX_SAFETY_SEGMENT_CHARACTERS = 800;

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

function isSafetyBoundary(text: string): boolean {
  return text.length >= MAX_SAFETY_SEGMENT_CHARACTERS;
}

/**
 * Converts OpenRouter SSE to the Gemini-shaped contract expected by the desktop.
 *
 * Each bounded sentence-sized segment is independently moderated before it is
 * released. This keeps the existing output safety gate, while avoiding the old
 * whole-response buffer that made first-token latency equal end-to-end latency.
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

  const stream = new ReadableStream<Uint8Array>({
    start(controller) {
      void (async () => {
        let tokensIn = 0;
        let tokensOut = 0;
        let lineBuffer = "";
        let pendingEvents: string[] = [];
        let decoder = new TextDecoder();
        let reader = upstream.getReader();
        let pending = { text: "", events: pendingEvents };
        let flush = async () => {
          if (pending.events.length === 0) return;
          const safetyError = await options.moderate(pending.text);
          if (safetyError) throw safetyError;
          controller.enqueue(encoder.encode(pending.events.join("")));
          pending.text = "";
          pending.events.length = 0;
        };
        let sawDone = false;

        const processLine = async (line: string) => {
          if (!line.startsWith("data:")) return;
          const payloadText = line.slice("data:".length).trim();
          if (!payloadText) return;
          if (payloadText === "[DONE]") {
            await flush();
            controller.enqueue(encoder.encode("data: [DONE]\n\n"));
            return;
          }
          try {
            const parsed = JSON.parse(payloadText);
            if (parsed?.error) throw new Error("OpenRouter returned an error");
            const text = responseText(parsed);
            if (parsed?.usage) {
              tokensIn = parsed.usage.prompt_tokens ?? tokensIn;
              tokensOut = parsed.usage.completion_tokens ?? tokensOut;
            }
            pending.events.push(`data: ${JSON.stringify(geminiCompatiblePayload(parsed))}\n\n`);
            pending.text += text;
            if (isSafetyBoundary(pending.text)) await flush();
          } catch (error) {
            if (error instanceof Error && error.message === "OpenRouter returned an error") throw error;
            // Ignore malformed provider keepalive chunks, matching the legacy adapter.
          }
        };

        try {
          while (true) {
            const next = await reader.read();
            if (next.done) break;
            lineBuffer += decoder.decode(next.value, { stream: true });
            const lines = lineBuffer.split(/\r?\n/);
            lineBuffer = lines.pop() ?? "";
            for (const line of lines) {
              if (line.trim() === "data: [DONE]") sawDone = true;
              await processLine(line);
            }
          }
          lineBuffer += decoder.decode();
          if (lineBuffer) {
            if (lineBuffer.trim() === "data: [DONE]") sawDone = true;
            await processLine(lineBuffer);
          }
          if (!sawDone) {
            await flush();
            controller.enqueue(encoder.encode("data: [DONE]\n\n"));
          }
          resolveCounts({ tokensIn, tokensOut });
          controller.close();
        } catch (error) {
          const failure = error instanceof Error ? error : new Error("OpenRouter stream failed");
          rejectCounts(failure);
          await reader.cancel(failure).catch(() => undefined);
          controller.error(failure);
        }
      })();
    },
  });

  return { stream, tokenCounts };
}
