const UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export function isRequestUUID(value: unknown): value is string {
  return typeof value === "string" && UUID_PATTERN.test(value);
}

export async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(value),
  );
  return Array.from(
    new Uint8Array(digest),
    (byte) => byte.toString(16).padStart(2, "0"),
  ).join("");
}

export async function resolveCheckoutRequestId(
  supplied: unknown,
  legacyIntent: string,
  nowMs = Date.now(),
): Promise<string> {
  if (isRequestUUID(supplied)) return supplied.toLowerCase();

  // Compatibility for already-released clients: retries for the same intent
  // share a key within a ten-minute window instead of creating duplicates.
  const bucket = Math.floor(nowMs / 600_000);
  const hex = await sha256Hex(`legacy:${legacyIntent}:${bucket}`);
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-5${hex.slice(13, 16)}-a${
    hex.slice(17, 20)
  }-${hex.slice(20, 32)}`;
}

export async function checkoutIntentFingerprint(
  value: Record<string, unknown>,
): Promise<string> {
  const ordered = Object.fromEntries(
    Object.entries(value).sort(([a], [b]) => a.localeCompare(b)),
  );
  return sha256Hex(JSON.stringify(ordered));
}

export async function stripeIdempotencyKey(
  kind: "customer" | "portal" | "checkout",
  userId: string,
  requestId: string,
  intentFingerprint: string,
): Promise<string> {
  const namespace = await sha256Hex(
    `${userId}:${requestId}:${intentFingerprint}:${kind}`,
  );
  return `meeting-flow-${kind}-${namespace}`;
}
