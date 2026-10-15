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
