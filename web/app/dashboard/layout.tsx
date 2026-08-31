import { redirect } from "next/navigation";
import { AppShell } from "@/components/app/app-shell";
import {
  displayName,
  getAccountSnapshot,
  initialsFor,
} from "@/lib/account";
import { getDownloadCta } from "@/lib/platform";

export default async function DashboardLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  const [snapshot, downloadCta] = await Promise.all([
    getAccountSnapshot(),
    getDownloadCta(),
  ]);

  if (!snapshot) {
    redirect("/sign-in?next=/dashboard");
  }

  const { user, plan, subscription, usage, isAdmin, currency } = snapshot;
  const effectiveCreditLimit =
    currency === "BDT"
      ? (plan?.credit_limit_bdt ?? plan?.credit_limit ?? 0)
      : (plan?.credit_limit ?? 0);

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
        creditsUsed: usage?.total_credits ?? 0,
        creditLimit: effectiveCreditLimit,
      }}
      isAdmin={isAdmin}
      downloadCta={downloadCta}
    >
      {children}
    </AppShell>
  );
}
