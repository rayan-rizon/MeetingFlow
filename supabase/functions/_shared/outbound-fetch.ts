export class OutboundRequestTimeoutError extends Error {
  constructor(readonly timeoutMs: number) {
    super(`Outbound request exceeded its ${timeoutMs} ms deadline`);
    this.name = "OutboundRequestTimeoutError";
  }
}

/**
 * Fetch with an end-to-end deadline. The timer remains active while the body is
 * consumed, so an upstream that sends headers and then stalls cannot pin an
 * Edge Function indefinitely. A caller-provided cancellation signal is kept.
 */
export async function fetchWithDeadline(
  input: RequestInfo | URL,
  init: RequestInit = {},
  timeoutMs: number,
  fetchImpl: typeof fetch = fetch,
): Promise<Response> {
  if (!Number.isFinite(timeoutMs) || timeoutMs <= 0) {
    throw new RangeError("timeoutMs must be a positive finite number");
  }

  const deadline = new AbortController();
  const timeoutError = new OutboundRequestTimeoutError(timeoutMs);
  const timer = setTimeout(() => deadline.abort(timeoutError), timeoutMs);
  const signal = init.signal
    ? AbortSignal.any([init.signal, deadline.signal])
    : deadline.signal;

  try {
    const response = await fetchImpl(input, { ...init, signal });
    if (!response.body) {
      clearTimeout(timer);
      return response;
    }

    const reader = response.body.getReader();
    const body = new ReadableStream<Uint8Array>({
      async pull(controller) {
        try {
          const next = await reader.read();
          if (next.done) {
            clearTimeout(timer);
            controller.close();
          } else {
            controller.enqueue(next.value);
          }
        } catch (error) {
          clearTimeout(timer);
          controller.error(deadline.signal.aborted ? timeoutError : error);
        }
      },
      async cancel(reason) {
        clearTimeout(timer);
        await reader.cancel(reason).catch(() => undefined);
      },
    });

    return new Response(body, response);
  } catch (error) {
    clearTimeout(timer);
    if (deadline.signal.aborted) throw timeoutError;
    throw error;
  }
}

export function isOutboundRequestTimeout(error: unknown): boolean {
  return error instanceof OutboundRequestTimeoutError ||
    (error instanceof DOMException && error.name === "TimeoutError");
}
