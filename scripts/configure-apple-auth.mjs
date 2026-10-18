#!/usr/bin/env node
// Keep private keys and generated client secrets out of source, logs and argv.
import { createPrivateKey, sign } from "node:crypto";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { parseArgs } from "node:util";
import { pathToFileURL } from "node:url";

export function createAppleClientSecret({ teamId, keyId, clientId, privateKey, now = Math.floor(Date.now() / 1000) }) {
  if (!/^[A-Z0-9]{10}$/.test(teamId ?? "") || !/^[A-Z0-9]{10}$/.test(keyId ?? "")) {
    throw new Error("Provide valid Apple Team ID and Key ID values.");
  }
  if (!/^[a-zA-Z0-9.-]+$/.test(clientId ?? "")) throw new Error("Provide the Apple Services ID.");
  const key = createPrivateKey(privateKey);
  if (key.asymmetricKeyType !== "ec" || key.asymmetricKeyDetails?.namedCurve !== "prime256v1") {
    throw new Error("The Apple signing key must use P-256.");
  }
  const expiresAt = now + 180 * 24 * 60 * 60;
  const encode = (value) => Buffer.from(JSON.stringify(value)).toString("base64url");
  const input = `${encode({ alg: "ES256", kid: keyId, typ: "JWT" })}.${encode({
    iss: teamId, iat: now, exp: expiresAt, aud: "https://appleid.apple.com", sub: clientId,
  })}`;
  const signature = sign("sha256", Buffer.from(input), { key, dsaEncoding: "ieee-p1363" });
  return { secret: `${input}.${signature.toString("base64url")}`, expiresAt };
}

async function main() {
  const { values } = parseArgs({ options: {
    check: { type: "boolean" }, apply: { type: "boolean" },
    "team-id": { type: "string" }, "key-id": { type: "string" },
    "client-id": { type: "string" }, "private-key-path": { type: "string" },
  } });
  const root = new URL("../", import.meta.url);
  const project = readFileSync(new URL("supabase/.temp/project-ref", root), "utf8").trim();
  // Deliberately bound to Meeting Flow; never configure another product's project.
  if (project !== "rapewbvtyyscdjrmpqxc") throw new Error("This script only configures the Meeting Flow Supabase project.");
  if (!values.check && (!values["team-id"] || !values["key-id"] || !values["client-id"] || !values["private-key-path"])) {
    throw new Error("Use --check, or provide --team-id, --key-id, --client-id and --private-key-path. Add --apply to save.");
  }
  if (!values.check && values["team-id"] !== "Z7X8K952S3") {
    throw new Error("Use Meeting Flow's Apple Developer team Z7X8K952S3.");
  }
  const token = process.env.SUPABASE_ACCESS_TOKEN || execFileSync("security", [
    "find-generic-password", "-s", "Supabase CLI", "-w",
  ], { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] }).trim();
  const endpoint = `https://api.supabase.com/v1/projects/${project}/config/auth`;
  const headers = { Authorization: `Bearer ${token}`, "Content-Type": "application/json" };
  async function config(method = "GET", body) {
    const response = await fetch(endpoint, { method, headers, body: body ? JSON.stringify(body) : undefined, signal: AbortSignal.timeout(30_000) });
    if (!response.ok) throw new Error(`Supabase auth configuration failed (HTTP ${response.status}).`);
    return response.json();
  }
  const current = await config();
  if (values.check) {
    console.log(JSON.stringify({ project, appleEnabled: current.external_apple_enabled,
      clientId: current.external_apple_client_id,
      secretConfigured: Boolean(current.external_apple_secret) }, null, 2));
    return;
  }
  const { secret, expiresAt } = createAppleClientSecret({ teamId: values["team-id"], keyId: values["key-id"],
    clientId: values["client-id"], privateKey: readFileSync(values["private-key-path"]) });
  const redirects = new Set((current.uri_allow_list ?? "").split(",").filter(Boolean));
  redirects.add("meetingflow://auth/callback");
  for (const origin of ["https://meetingflowapp.com", "https://www.meetingflowapp.com"]) {
    redirects.add(`${origin}/auth/callback`);
    redirects.add(`${origin}/auth/callback?**`);
  }
  if (values.apply) {
    await config("PATCH", { external_apple_enabled: true, external_apple_client_id: values["client-id"],
      external_apple_secret: secret, uri_allow_list: [...redirects].join(",") });
    const saved = await config();
    if (!saved.external_apple_enabled || saved.external_apple_client_id !== values["client-id"] ||
        [...redirects].some((redirect) => !(saved.uri_allow_list ?? "").split(",").includes(redirect))) {
      throw new Error("Saved Apple configuration did not match the requested settings.");
    }
  }
  console.log(JSON.stringify({ applied: Boolean(values.apply), project, teamId: values["team-id"],
    keyId: values["key-id"], clientId: values["client-id"],
    secretExpiresAt: new Date(expiresAt * 1000).toISOString(),
    note: values.apply ? "Configuration saved. Verify an actual Apple sign-in before release." : "Dry run only; add --apply to save. No secret was printed." }, null, 2));
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((error) => {
    // All setup errors are local validation/crypto errors or authored HTTP status
    // messages; API bodies and credentials are deliberately never included.
    console.error(`Apple auth setup failed: ${error instanceof Error ? error.message : "Unknown setup error"}`);
    process.exitCode = 1;
  });
}
