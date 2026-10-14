import { assertEquals } from "jsr:@std/assert@1";
import { HEARTBEAT_MS, shouldRecordHealth } from "./health.ts";

const now = Date.parse("2026-10-14T12:00:00Z");
const ago = (ms: number) => new Date(now - ms).toISOString();

Deno.test("failures are always recorded", () => {
  assertEquals(shouldRecordHealth("error", false, ago(1000), now), true);
});

Deno.test("a run that sent or suppressed mail is recorded", () => {
  assertEquals(shouldRecordHealth("ok", true, ago(1000), now), true);
});

Deno.test("an idle run inside the heartbeat window is skipped", () => {
  assertEquals(shouldRecordHealth("ok", false, ago(60_000), now), false);
  assertEquals(shouldRecordHealth("ok", false, ago(HEARTBEAT_MS - 1), now), false);
});

Deno.test("an idle run past the heartbeat window, or with no history, is recorded", () => {
  assertEquals(shouldRecordHealth("ok", false, ago(HEARTBEAT_MS), now), true);
  assertEquals(shouldRecordHealth("ok", false, null, now), true);
});
