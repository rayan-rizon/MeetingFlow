export type StripePrice = { id: string; active: boolean; currency: string; unit_amount: number; product: string; recurring?: { interval: string; interval_count: number } };
export type StripeRead = (path: string) => Promise<StripePrice>;
export type StripeWrite = (path: string, params: Record<string,string>, key?: string) => Promise<StripePrice>;

export async function preparePlanPrices(
  plan: { id: string; stripe_price_id_usd: string | null; stripe_price_id_usd_annual: string | null },
  monthly: number, annual: number, read: StripeRead, write: StripeWrite,
): Promise<{ stripe_price_id_usd: string | null; stripe_price_id_usd_annual: string | null }> {
  if (plan.id === 'free') {
    if (monthly !== 0 || annual !== 0) throw new Error('Free must remain free.');
    return { stripe_price_id_usd: null, stripe_price_id_usd_annual: null };
  }
  if (!Number.isSafeInteger(monthly) || !Number.isSafeInteger(annual) || monthly<=0 || annual<=0) throw new Error('Enter positive whole cents for both prices.');
  const seed = plan.stripe_price_id_usd ?? plan.stripe_price_id_usd_annual;
  if (!seed) throw new Error('This tier has no Stripe product configured.');
  const initial = await read(`/prices/${seed}`);
  const product = typeof initial.product === 'string' ? initial.product : null;
  if (!product) throw new Error('This tier has no Stripe product configured.');
  async function ensure(id: string | null, amount: number, interval: 'month'|'year') {
    let current = id === seed ? initial : null;
    if (id && !current) current=await read(`/prices/${id}`);
    if (current?.active && current.product===product && current.currency==='usd' && current.unit_amount===amount && current.recurring?.interval===interval && current.recurring?.interval_count===1) return current.id;
    const price=await write('/prices', { product: product!, currency:'usd', unit_amount:String(amount), 'recurring[interval]':interval, 'metadata[plan_id]':plan.id }, `mf-plan-price-${product}-${interval}-${amount}-v1`);
    if (!price.id) throw new Error('Stripe did not return a price.');
    return price.id;
  }
  // A database publication happens only after both amounts are prepared.
  const month=await ensure(plan.stripe_price_id_usd,monthly,'month');
  const year=await ensure(plan.stripe_price_id_usd_annual,annual,'year');
  return {stripe_price_id_usd:month,stripe_price_id_usd_annual:year};
}
