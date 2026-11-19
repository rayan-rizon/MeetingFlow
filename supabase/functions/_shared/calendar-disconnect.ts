export interface ConnectionRow {
  id: string;
  provider: "google" | "microsoft";
  refresh_token_encrypted: string;
}

export interface DisconnectDeps {
  /** Undefined when no encryption key is configured: nothing can be revoked. */
  decrypt?: (encrypted: string) => Promise<string>;
  revoke: (provider: ConnectionRow["provider"], token: string) => Promise<void>;
}

/**
 * Revokes every connection's token at its provider, one failure never stopping
 * the rest. The caller removes the rows regardless: a token that cannot be
 * revoked is still better gone from our side.
 */
export async function disconnectAll(rows: ConnectionRow[], deps: DisconnectDeps): Promise<{ attempted: number }> {
  const { decrypt } = deps;
  if (!decrypt) return { attempted: 0 };
  await Promise.allSettled(rows.map(async (row) => {
    await deps.revoke(row.provider, await decrypt(row.refresh_token_encrypted));
  }));
  return { attempted: rows.length };
}
