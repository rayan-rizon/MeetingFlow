import { useRef, useState } from "react";
import { annualTotalCents } from "@/lib/plans";
import { readUserResponse, userFailure, UserRequestError, type UserFailure } from "@/lib/user-errors";
import type { SelectablePlan, Billing } from "./plan-selector";

export function useBillingActions(plans: SelectablePlan[], billing: Billing, promoCode: string) {
  const [pending, setPending] = useState<string | null>(null);
  const [error, setError] = useState<UserFailure | null>(null);
  const retry = useRef<(() => void) | null>(null);
  const checkoutRequestIds = useRef<Record<string, string>>({});

  async function checkout(planId: string) {
    setPending(planId);
    retry.current = () => { void checkout(planId); };
    setError(null);
    const intentKey = [planId, billing, promoCode.trim().toUpperCase()].join(":");
    const requestId = checkoutRequestIds.current[intentKey] ?? crypto.randomUUID();
    checkoutRequestIds.current[intentKey] = requestId;
    try {
      const response = await fetch("/api/billing/checkout", {
        method: "POST",
        signal: AbortSignal.timeout(20_000),
        headers: {
          "Content-Type": "application/json",
          "Idempotency-Key": requestId,
        },
        // No `currency`: the server derives it from the request's geo-IP, so
        // sending one here would be ignored. It was previously trusted, which
        // made the local price available to anyone who edited the payload.
        body: JSON.stringify({
          planId,
          billingInterval: billing,
          expectedPriceCents: billing === "annual" ? annualTotalCents(plans.find(plan => plan.id === planId)!.price_usd_cents, plans.find(plan => plan.id === planId)!.price_usd_annual_cents) : plans.find(plan => plan.id === planId)!.price_usd_cents,
          promoCode: promoCode.trim() || undefined,
        }),
      });
      const payload = await readUserResponse<{ url?: string; }>(response, "checkout");
      if (typeof payload.url !== "string") throw new UserRequestError(userFailure("checkout"));
      delete checkoutRequestIds.current[intentKey];
      window.location.assign(payload.url);
    } catch (caught) {
      setError(userFailure("checkout", caught));
      setPending(null);
    }
  }

  // `cancel` opens Stripe's cancellation page, which carries the one-time
  // win-back offer; the general portal does not offer cancelling at all.
  async function openPortal(flow?: "cancel") {
    setPending(flow ?? "portal");
    retry.current = () => { void openPortal(flow); };
    setError(null);
    try {
      const response = await fetch("/api/billing/portal", {
        method: "POST",
        signal: AbortSignal.timeout(20_000),
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(flow ? { flow } : {}),
      });
      const payload = await readUserResponse<{ url?: string; }>(response, "portal");
      if (typeof payload.url !== "string") throw new UserRequestError(userFailure("portal"));
      window.location.assign(payload.url);
    } catch (caught) {
      setError(userFailure("portal", caught));
      setPending(null);
    }
  }

  return { pending, error, setError, retry, checkout, openPortal };
}
