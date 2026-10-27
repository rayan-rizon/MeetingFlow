import { strict as assert } from "node:assert";
import { userIdFromVerifiedJwt } from "./gateway-auth.ts";

const USER = "6f1c2a4e-9b7d-4c3e-8a21-0d5e6f7a8b9c";
const NOW = 1_800_000_000_000;

function jwt(claims: Record<string, unknown>): string {
  const encode = (value: unknown) =>
    btoa(JSON.stringify(value)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  return `Bearer ${encode({ alg: "HS256", typ: "JWT" })}.${encode(claims)}.signature`;
}

Deno.test("a signed-in user's token yields its user id", () => {
  assert.equal(userIdFromVerifiedJwt(jwt({ sub: USER, role: "authenticated", exp: NOW / 1000 + 600 }), NOW), USER);
});

Deno.test("keys and malformed or expired tokens are not a user", () => {
  for (const header of [
    null,
    "",
    "Bearer",
    "Bearer not-a-jwt",
    jwt({ role: "anon", exp: NOW / 1000 + 600 }),
    jwt({ role: "service_role", exp: NOW / 1000 + 600 }),
    jwt({ sub: "admin", role: "authenticated", exp: NOW / 1000 + 600 }),
    jwt({ sub: USER, role: "authenticated" }),
    jwt({ sub: USER, role: "authenticated", exp: NOW / 1000 - 1 }),
  ]) {
    assert.equal(userIdFromVerifiedJwt(header, NOW), null, String(header));
  }
});
