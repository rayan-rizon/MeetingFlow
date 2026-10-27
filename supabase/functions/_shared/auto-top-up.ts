// Decisions for automatic credit packs, kept free of I/O so they can be tested.

/** The saved card, or null when it can't be charged (none, expired, not a card). */
// deno-lint-ignore no-explicit-any
export function chargeableCard(paymentMethod: any, now = new Date()): { brand: string; last4: string } | null {
  const card = paymentMethod?.card;
  if (paymentMethod?.type !== "card" || !card?.last4) return null;
  const expired = card.exp_year < now.getUTCFullYear() ||
    (card.exp_year === now.getUTCFullYear() && card.exp_month < now.getUTCMonth() + 1);
  if (expired) return null;
  return { brand: String(card.brand ?? "card"), last4: String(card.last4) };
}

export type AutoChargeOutcome =
  | { kind: "succeeded"; intent: Record<string, unknown> }
  | { kind: "processing"; intentId?: string }
  // The bank needs the person (3-D Secure): nobody is there to approve it.
  | { kind: "authentication_required"; intentId: string }
  | { kind: "declined"; intentId?: string };

/**
 * What a confirmed off-session PaymentIntent request came back as. Stripe
 * answers a decline or an authentication demand on an off-session charge with
 * an error that still carries the PaymentIntent.
 */
// deno-lint-ignore no-explicit-any
export function autoChargeOutcome(response: { ok: boolean; status: number; data: any }): AutoChargeOutcome {
  const error = response.ok ? null : response.data?.error;
  const intent = response.ok ? response.data : error?.payment_intent;
  if (!intent) {
    if ((response.status === 400 || response.status === 402) && error?.type === "card_error") return { kind: "declined" };
    return { kind: "processing" };
  }
  if (intent.status === "succeeded") return { kind: "succeeded", intent };
  if (intent.status === "processing") return { kind: "processing", intentId: intent.id };
  if (intent.status === "requires_action" || error?.code === "authentication_required") {
    return { kind: "authentication_required", intentId: intent.id };
  }
  if (intent.status === "requires_payment_method" || error?.type === "card_error") {
    return { kind: "declined", intentId: intent.id };
  }
  return { kind: "processing", intentId: intent.id };
}

/** Why automatic charges stop until the person turns them on again. */
export function pauseReasonFor(outcome: AutoChargeOutcome): string | null {
  if (outcome.kind === "declined") return "card_declined";
  if (outcome.kind === "authentication_required") return "authentication_required";
  return null;
}
