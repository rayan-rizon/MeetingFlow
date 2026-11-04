/**
 * Input moderation and the credit reservation used to run one after the other
 * before every answer, and together they were the largest slice of the time
 * before the provider is even called (production logs, Oct 2026: 0.4-1.5 s).
 * Neither depends on the other, so they now run concurrently.
 *
 * What does not change: no provider work starts until both have passed, a
 * flagged or unscreenable input is never answered, and a reservation taken for
 * an input that is then refused is refunded at once, so it never costs credits.
 * When both refuse, the safety refusal wins, as it did when it ran first.
 */
export async function screenAndReserve<R>(
  screen: () => Promise<Response | null>,
  reserve: () => Promise<R | Response>,
  refund: () => Promise<void>,
): Promise<R | Response> {
  const [safetyError, reservation] = await Promise.all([screen(), reserve()]);
  if (safetyError) {
    if (!(reservation instanceof Response)) await refund();
    return safetyError;
  }
  return reservation;
}

/** What `generateWhileScreening` produced: the generation, or the refusal. */
export type ScreenedGeneration<T> = { blocked: Response } | { result: T };

/**
 * A live answer used to wait for input moderation before the model was even
 * called. That OpenAI round trip was 0.3-0.9 s and once 2.0 s (production
 * logs, Oct 2026), and the provider's own first token followed only after it.
 *
 * The model now starts as soon as the credit hold is in place, while
 * moderation finishes. Nothing reaches the client before a pass: the caller
 * returns the generation only once `screening` has resolved clean, and the
 * stream buffers whatever the provider sends meanwhile. On a refusal the
 * generation is aborted and handed to `discard`, so the provider stops
 * generating; the provider cost of that rare flagged input is ours, not the
 * user's.
 */
export async function generateWhileScreening<T>(
  screening: Promise<Response | null>,
  generate: (signal: AbortSignal) => Promise<T>,
  discard: (generation: Promise<T>) => Promise<void>,
): Promise<ScreenedGeneration<T>> {
  const controller = new AbortController();
  const generation = generate(controller.signal);
  // A refusal may arrive first; the generation's failure is then nobody's.
  generation.catch(() => undefined);
  let refusal: Response | null;
  try { refusal = await screening; }
  catch (error) {
    controller.abort();
    await discard(generation).catch(() => undefined);
    throw error;
  }
  if (refusal) {
    controller.abort();
    await discard(generation).catch(() => undefined);
    return { blocked: refusal };
  }
  return { result: await generation };
}

/** Resolves to the promise's value if it has already settled, else `undefined`. */
export async function settledValue<T>(promise: Promise<T>): Promise<T | undefined> {
  const pending = Symbol("pending");
  const value = await Promise.race([promise, Promise.resolve(pending)]);
  return value === pending ? undefined : value as T;
}
