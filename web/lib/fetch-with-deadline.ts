export class FetchDeadlineError extends Error {
  constructor(readonly timeoutMs: number) {
    super(`Upstream request exceeded its ${timeoutMs} ms deadline`);
    this.name = "FetchDeadlineError";
  }
}

/**
 * Fetch with a deadline that remains active until the response body is
 * consumed. This keeps a route handler from hanging after an upstream has
 * sent headers but stalled before its JSON body.
 */
export async function fetchWithDeadline(
  input: RequestInfo | URL,
  init: RequestInit = {},
  timeoutMs = 15_000,
  fetchImpl: typeof fetch = fetch,
): Promise<Response> {
  const deadline = new AbortController();
  const timeoutError = new FetchDeadlineError(timeoutMs);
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

export function isFetchDeadlineError(error: unknown): error is FetchDeadlineError {
  return error instanceof FetchDeadlineError;
}
