import { assertEquals } from "jsr:@std/assert@1";
import { isOwnEmail } from "./ownership.ts";

Deno.test("our own sender is kept", () => {
  assertEquals(isOwnEmail("Meeting Flow <hello@meetingflowapp.com>"), true);
  assertEquals(isOwnEmail("no-reply@MeetingFlowApp.com"), true);
});

Deno.test("another product on the shared account is dropped", () => {
  assertEquals(isOwnEmail("IELTS AI Pro <hello@ieltsai.pro>"), false);
  assertEquals(isOwnEmail("x@evil-meetingflowapp.com.example.org"), false);
});

Deno.test("a lookalike subdomain trick is not accepted", () => {
  assertEquals(isOwnEmail("a@meetingflowapp.com.attacker.io"), false);
});

Deno.test("a missing sender is kept rather than lost", () => {
  assertEquals(isOwnEmail(undefined), true);
  assertEquals(isOwnEmail(""), true);
});
