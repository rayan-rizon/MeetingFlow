import { strict as assert } from "node:assert";
import {
  buildAuthorizeUrl,
  decryptToken,
  encryptToken,
  identityFromIdToken,
  normalizeGoogleEvent,
  normalizeGraphEvent,
  hashClaimTicket,
  newClaimTicket,
  parseWindow,
  signState,
  upcomingOnly,
  verifyState,
} from "./calendar.ts";

const KEY = btoa(String.fromCharCode(...new Uint8Array(32).fill(7)));

Deno.test("a signed state round-trips and carries the user and provider", async () => {
  const token = await signState("user-1", "google", "secret", 1_000);
  const state = await verifyState(token, "secret", 1_100);
  assert.equal(state?.u, "user-1");
  assert.equal(state?.p, "google");
});

Deno.test("a state is rejected when expired, tampered with, or signed with another secret", async () => {
  const token = await signState("user-1", "google", "secret", 1_000);
  assert.equal(await verifyState(token, "secret", 1_000 + 601), null);
  assert.equal(await verifyState(token, "other-secret", 1_100), null);
  const [body, sig] = token.split(".");
  const forged = btoa(JSON.stringify({ u: "someone-else", p: "google", n: "x", exp: 99_999 }))
    .replace(/=+$/, "");
  assert.equal(await verifyState(`${forged}.${sig}`, "secret", 1_100), null);
  assert.equal(await verifyState(`${body}`, "secret", 1_100), null);
  assert.equal(await verifyState(null, "secret"), null);
  assert.equal(await verifyState(token, "", 1_100), null);
});

Deno.test("two states for the same user are never equal", async () => {
  assert.notEqual(await signState("u", "microsoft", "s", 1), await signState("u", "microsoft", "s", 1));
});

Deno.test("an encrypted token decrypts, and is different every time", async () => {
  const a = await encryptToken("refresh-token-123", KEY);
  const b = await encryptToken("refresh-token-123", KEY);
  assert.notEqual(a, b);
  assert.ok(!a.includes("refresh-token-123"));
  assert.equal(await decryptToken(a, KEY), "refresh-token-123");
});

Deno.test("a tampered or wrongly keyed token fails to decrypt", async () => {
  const stored = await encryptToken("secret-token", KEY);
  const flipped = stored.slice(0, -3) + (stored.endsWith("AAA") ? "BBB" : "AAA");
  await assert.rejects(() => decryptToken(flipped, KEY));
  const otherKey = btoa(String.fromCharCode(...new Uint8Array(32).fill(9)));
  await assert.rejects(() => decryptToken(stored, otherKey));
  await assert.rejects(() => decryptToken("v2.x.y", KEY));
  await assert.rejects(() => encryptToken("x", btoa("short")));
});

Deno.test("authorize URLs ask only for read access to events", () => {
  const google = new URL(buildAuthorizeUrl("google", "cid", "https://x/cb", "st"));
  assert.equal(google.searchParams.get("scope")?.includes("calendar.events.readonly"), true);
  assert.equal(google.searchParams.get("access_type"), "offline");
  assert.equal(google.searchParams.get("state"), "st");
  const microsoft = new URL(buildAuthorizeUrl("microsoft", "cid", "https://x/cb", "st"));
  const scopes = microsoft.searchParams.get("scope")!.split(" ");
  assert.ok(scopes.includes("Calendars.Read"));
  assert.ok(!scopes.includes("Calendars.ReadWrite"));
  assert.ok(scopes.includes("offline_access"));
});

function idToken(claims: Record<string, unknown>): string {
  const body = btoa(JSON.stringify(claims)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  return `h.${body}.s`;
}

Deno.test("the connected account is read from the id_token", () => {
  assert.deepEqual(identityFromIdToken(idToken({ sub: "123", email: "Ana@Acme.com" })), {
    id: "123",
    email: "ana@acme.com",
  });
  assert.deepEqual(identityFromIdToken(idToken({ sub: "9", preferred_username: "bo@corp.com" })), {
    id: "9",
    email: "bo@corp.com",
  });
  assert.equal(identityFromIdToken(idToken({ email: "no-sub@x.com" })), null);
  assert.equal(identityFromIdToken(undefined), null);
  assert.equal(identityFromIdToken("garbage"), null);
});

Deno.test("the event window must be ordered and at most two days", () => {
  assert.ok(parseWindow("2026-10-19T00:00:00Z", "2026-10-20T00:00:00Z"));
  assert.equal(parseWindow("2026-10-19T00:00:00Z", "2026-10-22T00:00:00Z"), null);
  assert.equal(parseWindow("2026-10-20T00:00:00Z", "2026-10-19T00:00:00Z"), null);
  assert.equal(parseWindow("nonsense", "2026-10-19T00:00:00Z"), null);
  assert.equal(parseWindow(1, 2), null);
});

Deno.test("a Google event is normalised, with the Meet link in location", () => {
  const event = normalizeGoogleEvent({
    id: "abc",
    summary: "Technical interview",
    start: { dateTime: "2026-10-19T10:00:00+01:00" },
    end: { dateTime: "2026-10-19T11:00:00+01:00" },
    location: "Room 2",
    hangoutLink: "https://meet.google.com/abc-defg-hij",
    attendees: [
      { email: "Me@Mine.com", self: true, responseStatus: "accepted" },
      { email: "ana@acme.com", displayName: "Ana" },
    ],
  }, "me@mine.com");
  assert.equal(event?.id, "google:abc");
  assert.equal(event?.start, "2026-10-19T09:00:00.000Z");
  assert.equal(event?.location, "Room 2 https://meet.google.com/abc-defg-hij");
  assert.deepEqual(event?.attendees[0], { name: "", email: "me@mine.com", self: true });
  assert.equal(event?.attendees[1].name, "Ana");
});

Deno.test("Google events that are not meetings to attend are dropped", () => {
  const base = { id: "1", start: { dateTime: "2026-10-19T10:00:00Z" }, end: { dateTime: "2026-10-19T11:00:00Z" } };
  assert.equal(normalizeGoogleEvent({ ...base, status: "cancelled" }, "a"), null);
  assert.equal(normalizeGoogleEvent({ id: "1", start: { date: "2026-10-19" }, end: { date: "2026-10-20" } }, "a"), null);
  assert.equal(normalizeGoogleEvent({ ...base, eventType: "focusTime" }, "a"), null);
  assert.equal(
    normalizeGoogleEvent({ ...base, attendees: [{ email: "a", self: true, responseStatus: "declined" }] }, "a"),
    null,
  );
  assert.equal(normalizeGoogleEvent({ summary: "no id" }, "a"), null);
});

Deno.test("a Graph event is read as UTC, marks itself, and carries the Teams link", () => {
  const event = normalizeGraphEvent({
    id: "AAMk",
    subject: "Scope review",
    start: { dateTime: "2026-10-19T09:00:00.0000000", timeZone: "UTC" },
    end: { dateTime: "2026-10-19T09:30:00.0000000", timeZone: "UTC" },
    location: { displayName: "" },
    onlineMeeting: { joinUrl: "https://teams.microsoft.com/l/meetup-join/x" },
    attendees: [
      { emailAddress: { name: "Me", address: "ME@corp.com" } },
      { emailAddress: { name: "Ana", address: "ana@acme.com" } },
    ],
    bodyPreview: "Agenda",
  }, "me@corp.com");
  assert.equal(event?.id, "microsoft:AAMk");
  assert.equal(event?.start, "2026-10-19T09:00:00.000Z");
  assert.equal(event?.location, "https://teams.microsoft.com/l/meetup-join/x");
  assert.equal(event?.attendees[0].self, true);
  assert.equal(event?.attendees[1].self, false);
});

Deno.test("Graph cancelled, all-day and declined events are dropped", () => {
  const base = { id: "1", start: { dateTime: "2026-10-19T09:00:00" }, end: { dateTime: "2026-10-19T10:00:00" } };
  assert.equal(normalizeGraphEvent({ ...base, isCancelled: true }, "a"), null);
  assert.equal(normalizeGraphEvent({ ...base, isAllDay: true }, "a"), null);
  assert.equal(normalizeGraphEvent({ ...base, responseStatus: { response: "declined" } }, "a"), null);
});

Deno.test("long free text is bounded", () => {
  const event = normalizeGoogleEvent({
    id: "1",
    summary: "x".repeat(1_000),
    description: "y".repeat(10_000),
    start: { dateTime: "2026-10-19T10:00:00Z" },
    end: { dateTime: "2026-10-19T11:00:00Z" },
    attendees: Array.from({ length: 80 }, (_, i) => ({ email: `p${i}@x.com` })),
  }, "a");
  assert.equal(event?.title.length, 300);
  assert.equal(event?.notes.length, 2_000);
  assert.equal(event?.attendees.length, 30);
});

Deno.test("upcomingOnly drops finished meetings and sorts", () => {
  const make = (id: string, start: string, end: string) => ({
    id,
    title: id,
    start,
    end,
    attendees: [],
    location: "",
    notes: "",
    source: "google" as const,
    account: "a",
  });
  const out = upcomingOnly([
    make("late", "2026-10-19T15:00:00Z", "2026-10-19T16:00:00Z"),
    make("done", "2026-10-19T08:00:00Z", "2026-10-19T09:00:00Z"),
    make("soon", "2026-10-19T11:00:00Z", "2026-10-19T12:00:00Z"),
  ], new Date("2026-10-19T10:00:00Z"));
  assert.deepEqual(out.map((e) => e.id), ["soon", "late"]);
});

Deno.test("a claim state carries the claim flag; a plain state does not", async () => {
  const claim = await verifyState(await signState("user-1", "google", "secret", 1_000, true), "secret", 1_100);
  assert.equal(claim?.c, true);
  const plain = await verifyState(await signState("user-1", "google", "secret", 1_000), "secret", 1_100);
  assert.equal(plain?.c, undefined);
});

Deno.test("claim tickets are random, long, and stored only as a hash", async () => {
  const a = await newClaimTicket();
  const b = await newClaimTicket();
  assert.notEqual(a.ticket, b.ticket);
  assert.ok(a.ticket.length >= 43);
  assert.equal(a.hash, await hashClaimTicket(a.ticket));
  assert.notEqual(a.hash, a.ticket);
  assert.match(a.hash, /^[0-9a-f]{64}$/);
});
