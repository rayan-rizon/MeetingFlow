/** Reading OpenRouter's replies, and reshaping them for the desktop apps. */

/** The text of one part of a content list: a plain string, or an object's `text`. */
function partText(part: unknown): string {
  if (typeof part === "string") return part;
  const text = (part as { text?: unknown } | null)?.text;
  return typeof text === "string" ? text : "";
}

/** Message content is text, or a list of parts; anything else has no text. */
export function openRouterContentText(value: unknown): string {
  if (typeof value === "string") return value;
  return Array.isArray(value) ? value.map(partText).join("") : "";
}

const firstChoice = (data: any) => data?.choices?.[0];

/** A streamed delta's text, else a whole message's. */
export function openRouterResponseText(data: any): string {
  const choice = firstChoice(data);
  return openRouterContentText(choice?.delta?.content ?? choice?.message?.content);
}

/**
 * The reply as `candidates` and `usageMetadata`, the shape the desktop apps read.
 * No text means no candidates; counts that were not reported are zero.
 */
export function toGeminiCompatibleOpenRouterPayload(data: any): Record<string, unknown> {
  const text = openRouterResponseText(data);
  const usage = data?.usage;
  const result: Record<string, unknown> = {
    candidates: text ? [{ content: { parts: [{ text }] } }] : [],
    ...responseMetadata(data),
  };
  if (usage) {
    result.usageMetadata = {
      promptTokenCount: usage.prompt_tokens ?? 0,
      candidatesTokenCount: usage.completion_tokens ?? 0,
      totalTokenCount: usage.total_tokens ?? 0,
    };
  }
  if (data?.error) result.error = data.error;
  return result;
}

/** Metadata describes the response received, never the model requested. */
function responseMetadata(data: any): Record<string, unknown> {
  const reported = { model: data?.model, provider: data?.provider, finishReason: firstChoice(data)?.finish_reason };
  return Object.fromEntries(Object.entries(reported).filter(([, value]) => typeof value === "string"));
}
