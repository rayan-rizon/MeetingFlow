// Shared by webhooks, saved-card status checks and the recovery worker.
// These paths may run concurrently; only the SQL transaction grants credits.
export const PURCHASE_UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Shown when an account without a paid plan tries to buy a Credit Boost pack. */
export const CREDIT_PACKS_NEED_PLAN =
  "Credit Boost packs are for paid plans. Choose a plan to get more credits every month.";

export async function fulfillPackPayment(db: any, payment: {
  userId: string; packId: string; orderId?: string; sessionId: string;
  paymentIntentId: string; amount: number; currency: string;
}): Promise<number> {
  const { error } = await db.rpc(
    payment.orderId ? "fulfill_credit_pack_order" : "fulfill_credit_pack_purchase",
    {
      ...(payment.orderId ? { p_order_id: payment.orderId } : { p_pack_id: payment.packId }),
      p_user_id: payment.userId, p_checkout_session_id: payment.sessionId,
      p_payment_intent_id: payment.paymentIntentId,
      p_currency: payment.currency, p_amount_cents: payment.amount,
    },
  );
  if (error) throw new Error(`Credit grant pending: ${error.message}`);
  const { data: purchase, error: lookupError } = await db.from("credit_pack_purchases")
    .select("user_id,pack_id,credits_granted").eq("stripe_payment_intent_id", payment.paymentIntentId).single();
  if (lookupError || purchase?.user_id !== payment.userId || purchase?.pack_id !== payment.packId ||
    !Number.isSafeInteger(purchase?.credits_granted)) throw new Error("Credit grant not confirmed");
  return purchase.credits_granted;
}

export type TopUpAttempt = {
  user_id: string; request_id: string; pack_id: string; amount_cents: number;
  customer_id: string; payment_intent_id: string | null; created_at: string;
};

// Recovery never creates a PaymentIntent or replays an expired Stripe key.
export async function reconcileTopUp(db: any, get: (path: string) => Promise<any>,
  cancel: (id: string) => Promise<any>, attempt: TopUpAttempt): Promise<{ status: string; credits?: number }> {
  let intent: any;
  if (attempt.payment_intent_id) {
    intent = await get(`/payment_intents/${attempt.payment_intent_id}`);
  } else {
    let after = "", complete = false;
    const from = Math.floor(new Date(attempt.created_at).getTime() / 1000) - 60;
    for (let page = 0; page < 20; page++) {
      const list = await get(`/payment_intents?customer=${encodeURIComponent(attempt.customer_id)}&created[gte]=${from}&limit=100${after ? `&starting_after=${encodeURIComponent(after)}` : ""}`);
      if (!Array.isArray(list.data)) throw new Error("Payment lookup unavailable");
      for (const item of list.data) {
        if (item.metadata?.source === "quick_top_up" && item.metadata?.supabase_user_id === attempt.user_id && item.metadata?.request_id === attempt.request_id) {
          if (intent && intent.id !== item.id) throw new Error("Multiple payments require review");
          intent = item;
        }
      }
      if (list.has_more === false) { complete = true; break; }
      if (!list.data.length) throw new Error("Incomplete payment lookup");
      after = list.data.at(-1).id;
    }
    if (!complete) return { status: "processing" };
    // Keep recent transport ambiguity occupied. After 24h the original
    // bounded request is over and an exhaustive Stripe lookup proved absence.
    if (!intent) {
      if (Date.now() - new Date(attempt.created_at).getTime() < 24 * 3600_000) return { status: "processing" };
      await resolve(db, attempt, "", "canceled");
      return { status: "declined" };
    }
  }
  if (intent.customer !== attempt.customer_id || intent.metadata?.app !== "meeting-flow" ||
    intent.metadata?.source !== "quick_top_up" || intent.metadata?.supabase_user_id !== attempt.user_id ||
    intent.metadata?.request_id !== attempt.request_id || intent.metadata?.pack_id !== attempt.pack_id ||
    (intent.metadata?.order_id !== undefined && intent.metadata.order_id !== attempt.request_id) ||
    intent.amount !== attempt.amount_cents || intent.currency !== "usd") throw new Error("Payment ownership or amount mismatch");
  if (intent.status === "succeeded") {
    if (intent.amount_received !== attempt.amount_cents) throw new Error("Payment not fully received");
    await resolve(db, attempt, intent.id, "succeeded");
    const credits = await fulfillPackPayment(db, {
      userId: attempt.user_id, packId: attempt.pack_id, orderId: intent.metadata.order_id,
      sessionId: intent.id, paymentIntentId: intent.id, amount: intent.amount_received, currency: "USD",
    });
    return { status: "succeeded", credits };
  }
  if (["canceled", "requires_payment_method", "requires_action", "requires_confirmation"].includes(intent.status)) {
    const canceled = intent.status === "canceled" ? intent : await cancel(intent.id);
    if (canceled.status === "canceled") {
      await resolve(db, attempt, intent.id, "canceled");
      return { status: "use_checkout" };
    }
  }
  return { status: "processing" };
}

export async function resolve(db: any, attempt: Pick<TopUpAttempt, "user_id" | "request_id">,
  intentId: string, state: string): Promise<void> {
  const { error } = await db.rpc("resolve_quick_top_up", {
    p_user_id: attempt.user_id, p_request_id: attempt.request_id,
    p_payment_intent_id: intentId, p_state: state,
  });
  if (error) throw new Error(`Payment state pending: ${error.message}`);
  if (state === "canceled") {
    const { error: orderError } = await db.from("credit_pack_orders").update({ canceled_at: new Date().toISOString() })
      .eq("id", attempt.request_id).eq("user_id", attempt.user_id).is("fulfilled_at", null);
    if (orderError) throw new Error("Purchase cancellation pending");
  }
}
