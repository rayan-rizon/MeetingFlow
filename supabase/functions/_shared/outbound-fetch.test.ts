import { strict as assert } from "node:assert";
import {
  OutboundRequestTimeoutError,
  fetchWithDeadline,
} from "./outbound-fetch.ts";

async function testNeverResolvingUpstreamIsAborted() {
  let observedSignal: AbortSignal | undefined;
  const neverFetch: typeof fetch = (_input, init) => {
    observedSignal = init?.signal ?? undefined;
    return new Promise<Response>((_resolve, reject) => {
      observedSignal?.addEventListener("abort", () => reject(observedSignal?.reason), {
        once: true,
      });
    });
  };

  const startedAt = performance.now();
  await assert.rejects(
    () => fetchWithDeadline("https://upstream.invalid", {}, 20, neverFetch),
    OutboundRequestTimeoutError,
  );
  assert.equal(observedSignal?.aborted, true);
  assert.ok(performance.now() - startedAt < 500);
}

async function testCallerCancellationIsPreserved() {
  const caller = new AbortController();
  const neverFetch: typeof fetch = (_input, init) =>
    new Promise<Response>((_resolve, reject) => {
      init?.signal?.addEventListener("abort", () => reject(init.signal?.reason), {
        once: true,
      });
    });

  const request = fetchWithDeadline(
    "https://upstream.invalid",
    { signal: caller.signal },
    5_000,
    neverFetch,
  );
  caller.abort(new DOMException("caller stopped", "AbortError"));

  await assert.rejects(request, (error: unknown) =>
    error instanceof DOMException && error.name === "AbortError"
  );
}

async function testSlowResponseBodyIsAbortedAfterHeaders() {
  const slowFetch: typeof fetch = async (_input, init) => new Response(
    new ReadableStream<Uint8Array>({
      start(controller) {
        controller.enqueue(new TextEncoder().encode("first"));
        init?.signal?.addEventListener(
          "abort",
          () => controller.error(init.signal?.reason),
          { once: true },
        );
        // Deliberately never close or enqueue again.
      },
    }),
  );

  const response = await fetchWithDeadline(
    "https://upstream.invalid",
    {},
    20,
    slowFetch,
  );
  const reader = response.body!.getReader();
  assert.equal(new TextDecoder().decode((await reader.read()).value), "first");
  await assert.rejects(() => reader.read(), OutboundRequestTimeoutError);
}

await testNeverResolvingUpstreamIsAborted();
await testCallerCancellationIsPreserved();
await testSlowResponseBodyIsAbortedAfterHeaders();
console.log("outbound fetch deadline tests passed");
