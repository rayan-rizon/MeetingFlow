/**
 * Meeting Flow's own Stripe customer-portal configuration.
 *
 * This Stripe account also bills another product, so its *default* portal
 * configuration is shared. That default has plan switching turned off, which
 * left subscribers no way to upgrade or downgrade even though checkout sends
 * them to the portal to do exactly that. Turning switching on in the default
 * would have offered every customer the other product's prices too — and a
 * Meeting Flow subscriber who switched to one would keep their plan here while
 * paying a price our webhook does not recognise.
 *
 * This configuration lists only Meeting Flow's plan prices, invoices upgrades
 * immediately (the allowance is prorated server-side to match), schedules
 * downgrades for the period end so a bigger allowance cannot be used and then
 * refunded, and cancels at the period end.
 */

// deno-lint-ignore no-explicit-any
type StripeGet = (path: string) => Promise<any>;
// deno-lint-ignore no-explicit-any
type StripePost = (path: string, params: Record<string, string>, idempotencyKey?: string) => Promise<any>;

const CONFIG_MARKER = "meeting-flow-portal";
const CONFIG_VERSION = "2";
const PRICE_COLUMNS = [
  "stripe_price_id_usd",
  "stripe_price_id_bdt",
  "stripe_price_id_usd_annual",
  "stripe_price_id_bdt_annual",
] as const;

let cachedConfigurationId: string | null = null;

/**
 * Returns the configuration id, or `undefined` when it cannot be ensured —
 * callers then fall back to the account default rather than failing to open
 * the portal at all.
 */
// deno-lint-ignore no-explicit-any
export async function meetingFlowPortalConfiguration(
  supabase: any,
  stripeGet: StripeGet,
  stripePost: StripePost,
): Promise<string | undefined> {
  try {
    return await ensureConfiguration(supabase, stripeGet, stripePost);
  } catch (err) {
    console.error("Meeting Flow portal configuration unavailable:", String(err));
    return undefined;
  }
}

// deno-lint-ignore no-explicit-any
async function ensureConfiguration(
  supabase: any,
  stripeGet: StripeGet,
  stripePost: StripePost,
): Promise<string> {
  if (cachedConfigurationId) return cachedConfigurationId;

  const existing = await stripeGet("/billing_portal/configurations?active=true&limit=100");
  // deno-lint-ignore no-explicit-any
  const match = (existing?.data ?? []).find((config: any) =>
    config?.metadata?.app === CONFIG_MARKER &&
    config?.metadata?.version === CONFIG_VERSION
  );
  if (match?.id) {
    cachedConfigurationId = match.id;
    return match.id;
  }

  const { data: plans, error } = await supabase
    .from("subscription_plans")
    .select(PRICE_COLUMNS.join(","))
    .eq("is_active", true);
  if (error) throw new Error(`Could not load plan prices: ${error.message}`);

  const priceIds = new Set<string>();
  for (const plan of plans ?? []) {
    for (const column of PRICE_COLUMNS) {
      const id = plan?.[column];
      if (typeof id === "string" && id.startsWith("price_")) priceIds.add(id);
    }
  }

  const pricesByProduct = new Map<string, string[]>();
  for (const priceId of priceIds) {
    const price = await stripeGet(`/prices/${priceId}`);
    if (!price?.active || typeof price.product !== "string") continue;
    const list = pricesByProduct.get(price.product) ?? [];
    list.push(price.id);
    pricesByProduct.set(price.product, list);
  }
  if (pricesByProduct.size === 0) {
    throw new Error("No active Meeting Flow plan prices found in Stripe");
  }

  const params: Record<string, string> = {
    "metadata[app]": CONFIG_MARKER,
    "metadata[version]": CONFIG_VERSION,
    "business_profile[headline]": "Manage your Meeting Flow subscription",
    "features[invoice_history][enabled]": "true",
    "features[payment_method_update][enabled]": "true",
    "features[customer_update][enabled]": "true",
    "features[customer_update][allowed_updates][0]": "name",
    "features[customer_update][allowed_updates][1]": "address",
    "features[customer_update][allowed_updates][2]": "tax_id",
    "features[subscription_cancel][enabled]": "true",
    "features[subscription_cancel][mode]": "at_period_end",
    "features[subscription_cancel][cancellation_reason][enabled]": "true",
    "features[subscription_cancel][cancellation_reason][options][0]": "too_expensive",
    "features[subscription_cancel][cancellation_reason][options][1]": "missing_features",
    "features[subscription_cancel][cancellation_reason][options][2]": "switched_service",
    "features[subscription_cancel][cancellation_reason][options][3]": "unused",
    "features[subscription_cancel][cancellation_reason][options][4]": "other",
    "features[subscription_update][enabled]": "true",
    "features[subscription_update][default_allowed_updates][0]": "price",
    "features[subscription_update][proration_behavior]": "always_invoice",
    "features[subscription_update][schedule_at_period_end][conditions][0][type]": "decreasing_item_amount",
    "features[subscription_update][schedule_at_period_end][conditions][1][type]": "shortening_interval",
  };
  let productIndex = 0;
  for (const [product, prices] of pricesByProduct) {
    params[`features[subscription_update][products][${productIndex}][product]`] = product;
    prices.forEach((price, priceIndex) => {
      params[`features[subscription_update][products][${productIndex}][prices][${priceIndex}]`] = price;
    });
    productIndex++;
  }

  const created = await stripePost(
    "/billing_portal/configurations",
    params,
    `${CONFIG_MARKER}-v${CONFIG_VERSION}`,
  );
  cachedConfigurationId = created.id;
  return created.id;
}
