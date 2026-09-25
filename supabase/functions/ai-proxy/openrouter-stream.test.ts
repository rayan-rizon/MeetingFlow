import { strict as assert } from "node:assert";
import { createModeratedOpenRouterSSEStream, isSafetyBoundary } from "./openrouter-stream.ts";
import { reportedCostUSD } from "./openrouter-cost.ts";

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

async function testBilledCostIsCapturedForSettlement() {
  // The final chunk carries usage; its `cost` is what settlement charges, because
  // the endpoint latency routing picked can be priced several-fold off the table.
  const usage = { prompt_tokens: 3104, completion_tokens: 72, total_tokens: 3176, cost: 0.00045472 };
  const upstream = new ReadableStream<Uint8Array>({
    start(controller) {
      controller.enqueue(encoder.encode(providerEvent("An answer.")));
      controller.enqueue(encoder.encode(`data: ${JSON.stringify({ choices: [], usage })}\n\n`));
      controller.enqueue(encoder.encode("data: [DONE]\n\n"));
      controller.close();
    },
  });
  const adapted = createModeratedOpenRouterSSEStream(upstream, { moderate: async () => null });
  await readAll(adapted.stream);
  assert.deepEqual(await adapted.tokenCounts, { tokensIn: 3104, tokensOut: 72, costUSD: 0.00045472 });

  assert.equal(reportedCostUSD({ cost: -1 }), undefined);
  assert.equal(reportedCostUSD({ cost: "0.1" }), undefined);
  assert.equal(reportedCostUSD(null), undefined);
}

async function testModerationIsPipelinedAndCumulative() {
  // Three sentences arrive at once. Every check must start before any verdict
  // is returned (pipelined, not queued), each check must see the whole answer
  // so far, and release must still be strictly in order.
  const upstream = new ReadableStream<Uint8Array>({
    start(controller) {
      controller.enqueue(encoder.encode(providerEvent("One sentence here.")));
      controller.enqueue(encoder.encode(providerEvent(" Two.")));
      controller.enqueue(encoder.encode(providerEvent(" Three.")));
      controller.enqueue(encoder.encode("data: [DONE]\n\n"));
      controller.close();
    },
  });
  const checked: string[] = [];
  const verdicts: Array<() => void> = [];
  const adapted = createModeratedOpenRouterSSEStream(upstream, {
    moderate: (text) => {
      checked.push(text);
      return new Promise((resolve) => verdicts.push(() => resolve(null)));
    },
  });
  const body = readAll(adapted.stream);
  while (checked.length < 3) await new Promise((r) => setTimeout(r, 1));
  assert.deepEqual(checked, ["One sentence here.", "One sentence here. Two.", "One sentence here. Two. Three."]);
  // Resolve out of order: the last verdict first must not release it early.
  verdicts[2]();
  verdicts[1]();
  verdicts[0]();
  const text = await body;
  assert.ok(text.indexOf("One sentence") < text.indexOf("Two") && text.indexOf("Two") < text.indexOf("Three"));
  assert.match(text, /data: \[DONE\]\n\n$/);
}

async function testFlaggedSegmentStopsTheStream() {
  const upstream = new ReadableStream<Uint8Array>({
    start(controller) {
      controller.enqueue(encoder.encode(providerEvent("A fine opening.")));
      controller.enqueue(encoder.encode(providerEvent(" Something unsafe.")));
      controller.enqueue(encoder.encode(providerEvent(" More text.")));
      controller.enqueue(encoder.encode("data: [DONE]\n\n"));
      controller.close();
    },
  });
  const adapted = createModeratedOpenRouterSSEStream(upstream, {
    moderate: async (text) => text.includes("unsafe") ? new Error("OpenRouter output blocked by safety policy") : null,
  });
  const reader = adapted.stream.getReader();
  let released = "";
  await assert.rejects(async () => {
    while (true) {
      const next = await reader.read();
      if (next.done) return;
      released += decoder.decode(next.value);
    }
  }, /blocked by safety policy/);
  assert.match(released, /A fine opening/);
  assert.doesNotMatch(released, /unsafe|More text/);
  await assert.rejects(() => adapted.tokenCounts, /blocked by safety policy/);
}

function testFirstSegmentReleasesAtAClause() {
  assert.equal(isSafetyBoundary("Yes,", true), false, "too short to judge");
  assert.equal(isSafetyBoundary("I led the migration to Postgres,", true), true);
  assert.equal(isSafetyBoundary("Yes.", true), true);
  assert.equal(isSafetyBoundary("I led the migration to Postgres,", false), false);
  assert.equal(isSafetyBoundary("It cut costs by a third.", false), true);
}

async function testUnmoderatedStreamPassesTheFirstWordsThroughAndAuditsTheWhole() {
  let releaseTail!: () => void;
  const tail = new Promise<void>((resolve) => { releaseTail = resolve; });
  const upstream = new ReadableStream<Uint8Array>({
    async start(controller) {
      // No clause boundary yet: a moderated stream would still be holding this.
      controller.enqueue(encoder.encode(providerEvent("I")));
      await tail;
      controller.enqueue(encoder.encode(providerEvent(" would start small.")));
      controller.enqueue(encoder.encode("data: [DONE]\n\n"));
      controller.close();
    },
  });
  let released = 0;
  let audited: string | null = null;
  const adapted = createModeratedOpenRouterSSEStream(upstream, {
    onFirstRelease: () => { released += 1; },
    onComplete: (text) => { audited = text; },
  });
  const reader = adapted.stream.getReader();
  const first = await reader.read();
  assert.match(decoder.decode(first.value), /"text":"I"/);
  assert.equal(released, 1);
  releaseTail();
  while (!(await reader.read()).done) { /* drain */ }
  assert.equal(audited, "I would start small.");
  assert.equal(released, 1);
}

async function main() {
  await testUnmoderatedStreamPassesTheFirstWordsThroughAndAuditsTheWhole();
  testFirstSegmentReleasesAtAClause();
  await testModerationIsPipelinedAndCumulative();
  await testFlaggedSegmentStopsTheStream();
  await testFirstSafeSegmentArrivesBeforeProviderCompletes();
  await testProviderErrorsDoNotExposeAResponse();
  await testBilledCostIsCapturedForSettlement();
  console.log("openrouter streaming adapter tests passed");
}

main();
