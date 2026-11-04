import { captureAccountCountry } from "@/lib/account-country";
import { redirect } from "next/navigation";
import { AppShell } from "@/components/app/app-shell";
import { AccountNotices, type CreditNotice } from "@/components/app/account-notices";
import {
  canBuyCreditPacks,
  displayName,
  getAccountSnapshot,
  initialsFor,
} from "@/lib/account";
import { creditRunway } from "@/lib/credit-runway";
import { getDownloadCta } from "@/lib/platform";
import { AccountUnavailableError } from "@/lib/service-outage";
import { ServiceOutage } from "@/components/app/service-outage";

export default async function DashboardLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  let snapshot: Awaited<ReturnType<typeof getAccountSnapshot>>;
  let downloadCta: Awaited<ReturnType<typeof getDownloadCta>>;
  try {
    [snapshot, downloadCta] = await Promise.all([
      getAccountSnapshot(),
      getDownloadCta(),
    ]);
  } catch (error) {
    // An outage is not a sign-out: keep the visitor here with the reason.
    if (error instanceof AccountUnavailableError) return <ServiceOutage />;
    throw error;
  }

  if (!snapshot) {
    redirect("/sign-in?next=/dashboard");
  }

  await captureAccountCountry(snapshot.user.id);

  const { user, plan, subscription, usage, isAdmin, credit, packCredits, serviceStatus } =
    snapshot;
  // The server-enforced limit (payment grace and plan lapse included). The
  // plan row alone showed a paid limit on a lapsed plan.
  const effectiveCreditLimit = credit?.credit_limit ?? plan?.credit_limit ?? 0;
  const creditsUsed = usage?.total_credits ?? 0;
  const usedPct = effectiveCreditLimit > 0 ? (creditsUsed / effectiveCreditLimit) * 100 : 0;
  const resetsAt = credit?.resets_at ?? subscription?.current_period_end ?? null;
  const canBuyPacks = canBuyCreditPacks(credit, plan);
  const creditNotice: CreditNotice = credit?.is_exhausted
    ? { kind: "exhausted", resetsAt, canBuyPacks }
    : creditRunway(Math.max(0, effectiveCreditLimit - creditsUsed) + packCredits, effectiveCreditLimit) !== "normal"
      ? { kind: "low", usedPct, resetsAt, canBuyPacks }
      : null;

  return (
    <AppShell
      user={{
        name: displayName(user),
        email: user.email ?? "",
        initials: initialsFor(user),
      }}
      plan={{
        name: plan?.name ?? "Free",
        planId: subscription?.plan_id ?? "free",
        isPaid: (plan?.price_usd_cents ?? 0) > 0,
        creditsUsed,
        creditLimit: effectiveCreditLimit,
        packCredits,
      }}
      isAdmin={isAdmin}
      downloadCta={downloadCta}
    >
      <AccountNotices service={serviceStatus} credit={creditNotice} />
      {children}
    </AppShell>
  );
}
