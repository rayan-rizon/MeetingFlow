import { strict as assert } from "node:assert";
import { createModeratedOpenRouterSSEStream } from "./openrouter-stream.ts";

const encoder = new TextEncoder();
const decoder = new TextDecoder();

function providerEvent(text: string): string {
  return `data: ${JSON.stringify({ choices: [{ delta: { content: text } }] })}\n\n`;
}

async function readAll(stream: ReadableStream<Uint8Array>): Promise<string> {
  const reader = stream.getReader();
  let value = "";
  while (true) {
    const next = await reader.read();
    if (next.done) return value;
    value += decoder.decode(next.value, { stream: true });
  }
}

async function testFirstSafeSegmentArrivesBeforeProviderCompletes() {
  let releaseTail!: () => void;
  const tail = new Promise<void>((resolve) => { releaseTail = resolve; });
  const upstream = new ReadableStream<Uint8Array>({
    async start(controller) {
      controller.enqueue(encoder.encode(providerEvent("A safe first sentence.")));
      await tail;
      controller.enqueue(encoder.encode(providerEvent(" A safe second sentence.")));
      controller.enqueue(encoder.encode("data: [DONE]\n\n"));
      controller.close();
    },
  });

  const adapted = createModeratedOpenRouterSSEStream(upstream, {
    moderate: async () => null,
  });
  const reader = adapted.stream.getReader();
  const first = await reader.read();
  assert.equal(first.done, false);
  assert.match(decoder.decode(first.value), /A safe first sentence/);

  // The provider has not yet completed. A buffered implementation would hang
  // here until `releaseTail()` and therefore cannot satisfy this assertion.
  releaseTail();
  let body = decoder.decode(first.value);
  while (true) {
    const next = await reader.read();
    if (next.done) break;
    body += decoder.decode(next.value);
  }
  assert.match(body, /A safe second sentence/);
  assert.match(body, /data: \[DONE\]/);
  assert.deepEqual(await adapted.tokenCounts, { tokensIn: 0, tokensOut: 0 });
}

async function testProviderErrorsDoNotExposeAResponse() {
  const upstream = new ReadableStream<Uint8Array>({
    start(controller) {
      controller.enqueue(encoder.encode(`data: ${JSON.stringify({ error: { message: "upstream failed" } })}\n\n`));
      controller.close();
    },
  });
  const adapted = createModeratedOpenRouterSSEStream(upstream, { moderate: async () => null });
  await assert.rejects(() => readAll(adapted.stream), /OpenRouter returned an error/);
  await assert.rejects(() => adapted.tokenCounts, /OpenRouter returned an error/);
}

async function main() {
  await testFirstSafeSegmentArrivesBeforeProviderCompletes();
  await testProviderErrorsDoNotExposeAResponse();
  console.log("openrouter streaming adapter tests passed");
}

main();
