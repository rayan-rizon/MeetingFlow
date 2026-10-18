import { test } from "node:test";
import assert from "node:assert/strict";
import { generateKeyPairSync, verify } from "node:crypto";
import { createAppleClientSecret } from "../scripts/configure-apple-auth.mjs";

const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
const pem = privateKey.export({ type: "pkcs8", format: "pem" });
const input = { teamId: "Z7X8K952S3", keyId: "TESTKEY123", clientId: "com.meetingflowapp.web", privateKey: pem, now: 1_792_281_600 };

test("Apple client secret is a verifiable ES256 JWT scoped to the Services ID", () => {
  const { secret, expiresAt } = createAppleClientSecret(input);
  const [header, payload, signature] = secret.split(".");
  assert.deepEqual(JSON.parse(Buffer.from(header, "base64url")), { alg: "ES256", kid: input.keyId, typ: "JWT" });
  assert.deepEqual(JSON.parse(Buffer.from(payload, "base64url")), {
    iss: input.teamId, sub: input.clientId, aud: "https://appleid.apple.com", iat: input.now, exp: expiresAt,
  });
  assert.equal(expiresAt - input.now, 180 * 24 * 60 * 60);
  assert.equal(Buffer.from(signature, "base64url").length, 64);
  assert.equal(verify("sha256", Buffer.from(`${header}.${payload}`), { key: publicKey, dsaEncoding: "ieee-p1363" }, Buffer.from(signature, "base64url")), true);
  assert.equal(verify("sha256", Buffer.from(`${header}.${payload}tampered`), { key: publicKey, dsaEncoding: "ieee-p1363" }, Buffer.from(signature, "base64url")), false);
});

test("client-secret generation refuses invalid identifiers and non-P256 keys", () => {
  for (const invalid of [{ teamId: "" }, { keyId: "bad" }, { clientId: "apple&redirect=evil" }]) {
    assert.throws(() => createAppleClientSecret({ ...input, ...invalid }));
  }
  const other = generateKeyPairSync("ec", { namedCurve: "secp384r1" });
  assert.throws(() => createAppleClientSecret({ ...input, privateKey: other.privateKey.export({ type: "pkcs8", format: "pem" }) }), /P-256/);
});
