export interface StripeEventCursor {
  id: string;
  type: string;
  created: number;
}

export function stripeEventCursor(event: unknown): StripeEventCursor {
  if (typeof event !== "object" || event === null) {
    throw new Error("Stripe event is missing its id, type, or created timestamp");
  }
  const candidate = event as Record<string, unknown>;
  if (
    typeof candidate.id !== "string" || !candidate.id ||
    typeof candidate.type !== "string" || !candidate.type ||
    !Number.isInteger(candidate.created) || (candidate.created as number) < 0
  ) {
    throw new Error("Stripe event is missing its id, type, or created timestamp");
  }
  return {
    id: candidate.id,
    type: candidate.type,
    created: candidate.created as number,
  };
}

/**
 * Compare a stored Stripe event cursor with an incoming cursor.
 * Returns 1 when incoming is newer, 0 for a duplicate, and -1 when stale.
 * Event IDs provide a deterministic tie-break for Stripe's second-resolution
 * `created` timestamp; the database RPC applies the same comparison atomically.
 */
export function compareStripeEventCursor(
  currentCreated: number | null,
  currentEventId: string | null,
  incomingCreated: number,
  incomingEventId: string,
): -1 | 0 | 1 {
  if (currentCreated == null || currentEventId == null) return 1;
  if (incomingCreated > currentCreated) return 1;
  if (incomingCreated < currentCreated) return -1;
  if (incomingEventId === currentEventId) return 0;
  return incomingEventId > currentEventId ? 1 : -1;
}
