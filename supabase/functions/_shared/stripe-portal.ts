/**
 * Meeting Flow's own Stripe customer-portal configurations.
 *
 * This Stripe account also bills another product, so its *default* portal
 * configuration is shared. That default has plan switching turned off, which
 * left subscribers no way to upgrade or downgrade even though checkout sends
 * them to the portal to do exactly that. Turning switching on in the default
 * would have offered every customer the other product's prices too — and a
 * Meeting Flow subscriber who switched to one would keep their plan here while
 * paying a price our webhook does not recognise.
 *
 * These configurations list only Meeting Flow's plan prices, invoice upgrades
 * immediately (the allowance is prorated server-side to match) and schedule
 * downgrades for the period end so a bigger allowance cannot be used and then
 * refunded.
 *
 * There are two, because Stripe attaches a retention offer only to the
 * cancellation *deep link*, and that link requires cancelling to be enabled in
 * its configuration:
 *
 *   - `manage` — plans, card and invoices, with cancelling switched off, so
 *     every cancellation goes through our "Cancel subscription" action;
 *   - `cancel` — the same plus cancelling at the period end, used only for
 *     that action (and for renewing a subscription already set to end).
 */

// deno-lint-ignore no-explicit-any
type StripeGet = (path: string) => Promise<any>;
// deno-lint-ignore no-explicit-any
type StripePost = (path: string, params: Record<string, string>, idempotencyKey?: string) => Promise<any>;

export type PortalPurpose = "manage" | "cancel";

const CONFIGS: Record<PortalPurpose, { marker: string; version: string; cancel: boolean }> = {
  // Versions bumped 2026-09-27 so both configurations are rebuilt without the
  // retired BDT prices.
  manage: { marker: "meeting-flow-portal", version: "4", cancel: false },
  cancel: { marker: "meeting-flow-portal-cancel", version: "2", cancel: true },
};

const PRICE_COLUMNS = [
  // USD only: BDT pricing was retired 2026-09-27. A grandfathered BDT
  // subscription can still manage its card and cancel; Stripe does not let a
  // subscription switch currency, so it was never offered these anyway.
  "stripe_price_id_usd",
  "stripe_price_id_usd_annual",
] as const;

const cachedConfigurationIds: Record<string, string> = {};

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
  purpose: PortalPurpose = "manage",
): Promise<string | undefined> {
  try {
    return await ensureConfiguration(supabase, stripeGet, stripePost, purpose);
  } catch (err) {
    console.error(`Meeting Flow ${purpose} portal configuration unavailable:`, String(err));
    return undefined;
  }
}

/** Active Meeting Flow plan prices, grouped by Stripe product. */
// deno-lint-ignore no-explicit-any
export async function meetingFlowPlanProducts(
  supabase: any,
  stripeGet: StripeGet,
): Promise<Map<string, string[]>> {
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
  return pricesByProduct;
}

// deno-lint-ignore no-explicit-any
async function ensureConfiguration(
  supabase: any,
  stripeGet: StripeGet,
  stripePost: StripePost,
  purpose: PortalPurpose,
): Promise<string> {
  const spec = CONFIGS[purpose];
  const { data: catalogue, error: catalogueError } = await supabase.from("subscription_plans").select(PRICE_COLUMNS.join(",")).eq("is_active", true);
  if (catalogueError) throw new Error("Could not read portal catalogue");
  const ids = (catalogue ?? []).flatMap((plan: Record<string, string>) => PRICE_COLUMNS.map(key => plan[key]).filter(Boolean)).sort();
  const hash = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(JSON.stringify(ids)));
  const catalogueKey = Array.from(new Uint8Array(hash)).map(value => value.toString(16).padStart(2,"0")).join("").slice(0,24);
  const cacheKey = `${purpose}:${catalogueKey}`;
  const cached = cachedConfigurationIds[cacheKey];
  if (cached) return cached;

  const existing = await stripeGet("/billing_portal/configurations?active=true&limit=100");
  // deno-lint-ignore no-explicit-any
  const match = (existing?.data ?? []).find((config: any) =>
    config?.metadata?.app === spec.marker &&
    config?.metadata?.version === spec.version && config?.metadata?.catalogue === catalogueKey
  );
  if (match?.id) {
    cachedConfigurationIds[cacheKey] = match.id;
    return match.id;
  }

  const pricesByProduct = await meetingFlowPlanProducts(supabase, stripeGet);
  if (pricesByProduct.size === 0) {
    throw new Error("No active Meeting Flow plan prices found in Stripe");
  }

  const params: Record<string, string> = {
    "metadata[app]": spec.marker,
    "metadata[version]": spec.version,
    "metadata[catalogue]": catalogueKey,
    "business_profile[headline]": "Manage your Meeting Flow subscription",
    "features[invoice_history][enabled]": "true",
    "features[payment_method_update][enabled]": "true",
    "features[customer_update][enabled]": "true",
    "features[customer_update][allowed_updates][0]": "name",
    "features[customer_update][allowed_updates][1]": "address",
    "features[customer_update][allowed_updates][2]": "tax_id",
    "features[subscription_cancel][enabled]": spec.cancel ? "true" : "false",
    "features[subscription_update][enabled]": "true",
    "features[subscription_update][default_allowed_updates][0]": "price",
    "features[subscription_update][proration_behavior]": "always_invoice",
    "features[subscription_update][schedule_at_period_end][conditions][0][type]": "decreasing_item_amount",
    "features[subscription_update][schedule_at_period_end][conditions][1][type]": "shortening_interval",
  };
  if (spec.cancel) {
    Object.assign(params, {
      "features[subscription_cancel][mode]": "at_period_end",
      "features[subscription_cancel][cancellation_reason][enabled]": "true",
      "features[subscription_cancel][cancellation_reason][options][0]": "too_expensive",
      "features[subscription_cancel][cancellation_reason][options][1]": "missing_features",
      "features[subscription_cancel][cancellation_reason][options][2]": "switched_service",
      "features[subscription_cancel][cancellation_reason][options][3]": "unused",
      "features[subscription_cancel][cancellation_reason][options][4]": "other",
    });
  }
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
    `${spec.marker}-v${spec.version}-${catalogueKey}`,
  );
  cachedConfigurationIds[cacheKey] = created.id;
  return created.id;
}
