import { strict as assert } from "node:assert";
import { type ModerationVerdict, ScreenedInstructionCache } from "./instruction-screen.ts";

const assertEquals: typeof assert.equal = assert.equal;

function counter(verdicts: ModerationVerdict[]) {
  let calls = 0;
  return {
    moderate: async (_text: string): Promise<ModerationVerdict> => verdicts[Math.min(calls++, verdicts.length - 1)],
    get calls() {
      return calls;
    },
  };
}

Deno.test("a cleared instruction is screened once, then served from the cache", async () => {
  const cache = new ScreenedInstructionCache();
  const mod = counter(["clear"]);
  assertEquals(await cache.screen("profile text", mod.moderate), "clear");
  assertEquals(await cache.screen("profile text", mod.moderate), "clear");
  assertEquals(mod.calls, 1);
});

Deno.test("a flagged instruction is never cached and stays blocked", async () => {
  const cache = new ScreenedInstructionCache();
  const mod = counter(["flagged"]);
  assertEquals(await cache.screen("bad", mod.moderate), "flagged");
  assertEquals(await cache.screen("bad", mod.moderate), "flagged");
  assertEquals(mod.calls, 2);
  assertEquals(cache.size, 0);
});

Deno.test("an instruction passed while moderation was down is screened again", async () => {
  const cache = new ScreenedInstructionCache();
  const mod = counter(["unavailable", "flagged"]);
  assertEquals(await cache.screen("text", mod.moderate), "unavailable");
  assertEquals(await cache.screen("text", mod.moderate), "flagged");
  assertEquals(mod.calls, 2);
});

Deno.test("a different instruction is not covered by another's verdict", async () => {
  const cache = new ScreenedInstructionCache();
  const mod = counter(["clear", "flagged"]);
  await cache.screen("honest profile", mod.moderate);
  assertEquals(await cache.screen("honest profile ", mod.moderate), "flagged");
});

Deno.test("entries expire and the cache is bounded", async () => {
  let now = 0;
  const cache = new ScreenedInstructionCache(1_000, 2, () => now);
  const mod = counter(["clear"]);
  await cache.screen("a", mod.moderate);
  now = 1_001;
  await cache.screen("a", mod.moderate);
  assertEquals(mod.calls, 2);
  await cache.screen("b", mod.moderate);
  await cache.screen("c", mod.moderate);
  assertEquals(cache.size, 2);
});

Deno.test("empty instructions need no moderation", async () => {
  const cache = new ScreenedInstructionCache();
  const mod = counter(["flagged"]);
  assertEquals(await cache.screen("   ", mod.moderate), "clear");
  assertEquals(mod.calls, 0);
});
