export interface ResponseBudgetSnapshot {
  burstRemaining: number;
  shedBackground: boolean;
}

/// Clone a successful provider response and attach limiter headroom when the
/// request used the generation budget. STT requests intentionally pass `null`.
/// Keeping the snapshot as an argument prevents request-local limiter state
/// from being referenced outside the branch that created it.
export function annotateResponseWithBudget(
  response: Response,
  budget: ResponseBudgetSnapshot | null,
): Response {
  const annotated = new Response(response.body, response);
  if (!budget) return annotated;

  annotated.headers.set("x-budget-remaining", budget.burstRemaining.toFixed(1));
  if (budget.shedBackground) annotated.headers.set("x-shed-background", "1");
  return annotated;
}
