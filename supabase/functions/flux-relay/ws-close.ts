// Deno's WebSocket.close() only accepts 1000 or 3000–4999 and throws
// InvalidAccessError for the registered 1008/1009/1011/1012 codes. The relay
// used those, so every error path threw inside an event handler, the isolate
// died with "event loop error", and the metered lease was never finalized.
// Map them into the application range (1011 -> 4011) so the close always
// reaches the peer and the caller can carry on to settle the lease.
export function safeCloseCode(code: number): number {
  if (code === 1000) return 1000;
  if (code >= 3000 && code <= 4999) return code;
  if (code >= 1001 && code <= 1999) return 4000 + (code - 1000);
  return 4000;
}

/** Close a socket without ever throwing; returns whether a close was issued. */
export function closeQuietly(
  socket: { readyState: number; close(code?: number, reason?: string): void } | null | undefined,
  code: number,
  reason: string,
): boolean {
  if (!socket || socket.readyState >= 2) return false;
  try {
    socket.close(safeCloseCode(code), reason.slice(0, 120));
    return true;
  } catch {
    return false;
  }
}
