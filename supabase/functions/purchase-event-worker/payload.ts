import type { ConfirmedPurchase } from "../stripe-webhook/purchase.ts";

export function googlePurchase(
  p: ConfirmedPurchase,
  ids: Record<string, string | null>,
  consentAt: string,
) {
  return {
    client_id: ids.client_id,
    timestamp_micros: new Date(p.occurred_at).getTime() * 1000,
    consent: { ad_user_data: "DENIED", ad_personalization: "DENIED" },
    events: [{
      name: "purchase",
      params: {
        transaction_id: p.transaction_id,
        currency: p.currency,
        value: p.amount_cents / 100,
        purchase_type: p.purchase_type,
        engagement_time_msec: 1,
        // A renewal months later must not reuse an old browser session.
        ...(ids.session_id &&
            new Date(p.occurred_at).getTime() - new Date(consentAt).getTime() <
              86400000
          ? { session_id: ids.session_id }
          : {}),
        items: [{
          item_id: p.product_id,
          item_name: p.product_id,
          item_category: p.purchase_type,
          price: p.amount_cents / 100,
          quantity: 1,
        }],
      },
    }],
  };
}

export function metaPurchase(
  p: ConfirmedPurchase,
  ids: Record<string, string | null>,
) {
  return {
    data: [{
      event_name: "Purchase",
      event_id: p.transaction_id,
      event_time: Math.floor(new Date(p.occurred_at).getTime() / 1000),
      // Stripe is a hosted web checkout even when launched by the desktop app.
      action_source: "website",
      event_source_url: "https://www.meetingflowapp.com/pricing",
      user_data: { fbp: ids.fbp, ...(ids.fbc ? { fbc: ids.fbc } : {}) },
      custom_data: {
        currency: p.currency,
        value: p.amount_cents / 100,
        order_id: p.transaction_id,
        content_type: "product",
        content_ids: [p.product_id],
        contents: [{
          id: p.product_id,
          quantity: 1,
          item_price: p.amount_cents / 100,
        }],
        purchase_type: p.purchase_type,
      },
    }],
  };
}
