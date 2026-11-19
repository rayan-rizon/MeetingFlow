import { strict as assert } from "node:assert";
import { disconnectAll, type ConnectionRow } from "./calendar-disconnect.ts";

const rows: ConnectionRow[] = [
  { id: "a", provider: "google", refresh_token_encrypted: "enc-a" },
  { id: "b", provider: "microsoft", refresh_token_encrypted: "enc-b" },
  { id: "c", provider: "google", refresh_token_encrypted: "enc-c" },
];

Deno.test("every connection is revoked at its provider with the decrypted token", async () => {
  const revoked: string[] = [];
  const result = await disconnectAll(rows, {
    decrypt: async (value) => value.replace("enc-", "plain-"),
    revoke: async (provider, token) => { revoked.push(`${provider}:${token}`); },
  });
  assert.deepEqual(revoked.sort(), ["google:plain-a", "google:plain-c", "microsoft:plain-b"]);
  assert.equal(result.attempted, 3);
});

Deno.test("one token that cannot be decrypted or revoked does not stop the others", async () => {
  const revoked: string[] = [];
  const result = await disconnectAll(rows, {
    decrypt: async (value) => { if (value === "enc-a") throw new Error("bad key"); return value; },
    revoke: async (_provider, token) => { if (token === "enc-b") throw new Error("provider down"); revoked.push(token); },
  });
  assert.deepEqual(revoked, ["enc-c"]);
  assert.equal(result.attempted, 3);
});

Deno.test("without an encryption key nothing is revoked and the call still completes", async () => {
  let called = false;
  const result = await disconnectAll(rows, { decrypt: undefined, revoke: async () => { called = true; } });
  assert.equal(called, false);
  assert.equal(result.attempted, 0);
});
