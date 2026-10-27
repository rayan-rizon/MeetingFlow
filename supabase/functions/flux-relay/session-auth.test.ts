import { strict as assert } from "node:assert";
import { AuthClient } from "npm:@supabase/auth-js@2.118.0";
import { verifiedSessionUserId } from "./session-auth.ts";

const USER = "6f1c2a4e-9b7d-4c3e-8a21-0d5e6f7a8b9c";
const AUTH_URL = "https://project.test/auth/v1";
const KID = "test-key";

const signingKeys = await crypto.subtle.generateKey(
  { name: "ECDSA", namedCurve: "P-256" },
  true,
  ["sign", "verify"],
);
const otherKeys = await crypto.subtle.generateKey(
  { name: "ECDSA", namedCurve: "P-256" },
  true,
  ["sign", "verify"],
);
const publicJwk = {
  ...(await crypto.subtle.exportKey("jwk", signingKeys.publicKey)),
  kid: KID,
  alg: "ES256",
  use: "sig",
};

const encode = (bytes: Uint8Array) =>
  btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const encodeJson = (value: unknown) => encode(new TextEncoder().encode(JSON.stringify(value)));

async function es256(claims: Record<string, unknown>, key = signingKeys.privateKey): Promise<string> {
  const signed = `${encodeJson({ alg: "ES256", typ: "JWT", kid: KID })}.${encodeJson(claims)}`;
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    new TextEncoder().encode(signed),
  );
  return `${signed}.${encode(new Uint8Array(signature))}`;
}

const exp = () => Math.floor(Date.now() / 1000) + 600;

/** A real supabase-js auth client whose network is recorded: the JWKS endpoint
 *  answers, and any other call (the Auth server's /user) fails the test. */
function client(storageKey: string) {
  const requests: string[] = [];
  const fetch = ((input: string | URL | Request) => {
    const url = String(input instanceof Request ? input.url : input);
    requests.push(new URL(url).pathname);
    if (url === `${AUTH_URL}/.well-known/jwks.json`) {
      return Promise.resolve(Response.json({ keys: [publicJwk] }));
    }
    return Promise.resolve(Response.json({ message: "unexpected Auth server call" }, { status: 500 }));
  }) as typeof globalThis.fetch;
  const auth = new AuthClient({ url: AUTH_URL, storageKey, persistSession: false, autoRefreshToken: false, fetch });
  return { auth, requests };
}

Deno.test("a signed-in user's ES256 token is verified locally, the JWKS fetched once", async () => {
  const { auth, requests } = client("verify-user");
  for (let i = 0; i < 3; i++) {
    const token = await es256({ sub: USER, role: "authenticated", exp: exp() });
    assert.deepEqual(await verifiedSessionUserId(auth, token), { userId: USER });
  }
  // One JWKS fetch for three connections, and never the Auth server's /user.
  assert.deepEqual(requests, ["/auth/v1/.well-known/jwks.json"]);
});

Deno.test("project keys, forged, expired and malformed tokens are refused", async () => {
  const { auth, requests } = client("verify-refusals");
  for (const [label, token] of [
    ["anon key", await es256({ role: "anon", exp: exp() })],
    ["service-role key", await es256({ role: "service_role", exp: exp() })],
    ["non-UUID subject", await es256({ sub: "admin", role: "authenticated", exp: exp() })],
    ["no expiry", await es256({ sub: USER, role: "authenticated" })],
    ["expired", await es256({ sub: USER, role: "authenticated", exp: Math.floor(Date.now() / 1000) - 1 })],
    ["signed by another key", await es256({ sub: USER, role: "authenticated", exp: exp() }, otherKeys.privateKey)],
    ["claims edited after signing", await (async () => {
      const [header, , signature] = (await es256({ sub: USER, role: "anon", exp: exp() })).split(".");
      return `${header}.${encodeJson({ sub: USER, role: "authenticated", exp: exp() })}.${signature}`;
    })()],
    ["not a JWT", "not-a-jwt"],
  ]) {
    const result = await verifiedSessionUserId(auth, token);
    assert.ok("refusal" in result, `${label} was accepted`);
  }
  assert.ok(!requests.includes("/auth/v1/user"), "a refusal asked the Auth server");
});

Deno.test("a verifier that throws is a refusal, not a crash", async () => {
  const result = await verifiedSessionUserId(
    { getClaims: () => Promise.reject(new Error("JWKS unreachable")) },
    "token",
  );
  assert.deepEqual(result, { refusal: "JWKS unreachable" });
});
