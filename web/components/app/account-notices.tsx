"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { BatteryLow, CloudOff, TriangleAlert } from "lucide-react";
import { Deck } from "@/components/console/kit";

/** Row from `get_service_status()`: only features that are not healthy. */
export type ServiceNotice = {
  feature: string;
  status: "down" | "degraded";
  message: string;
  since: string | null;
};

export type CreditNotice =
  | { kind: "exhausted"; resetsAt: string | null; canBuyPacks: boolean }
  | { kind: "low"; usedPct: number; resetsAt: string | null; canBuyPacks: boolean }
  | null;

function formatDay(iso: string | null): string {
  if (!iso) return "";
  return new Date(iso).toLocaleDateString(undefined, { month: "short", day: "numeric" });
}

/**
 * Account-wide notices shown above every dashboard page: a provider outage the
 * user would otherwise discover mid-meeting, and a credit balance that is gone
 * or nearly gone. The billing page renders its own, richer credit banners, so
 * the credit notice is skipped there.
 */
export function AccountNotices({
  service,
  credit,
}: {
  service: ServiceNotice[] | null;
  credit: CreditNotice;
}) {
  const pathname = usePathname();
  const showCredit = credit && !pathname.startsWith("/dashboard/billing");
  if (service !== null && !service.length && !showCredit) return null;

  return (
    <div className="mb-4 space-y-2" role="status" aria-live="polite">
      {service === null ? <Deck className="border-hairline-subtle px-4 py-3 text-[12px] text-ink-secondary">
        <p>We couldn’t check service status just now. Your account is still available.</p>
        <p className="mt-1">Refresh this page to check again. If a feature is unavailable, try again later.</p>
      </Deck> : null}
      {(service ?? []).map((notice) => {
        const down = notice.status === "down";
        return (
          <Deck
            key={notice.feature}
            className={
              down
                ? "flex items-start gap-3 border-danger/25 bg-danger-dim px-4 py-3"
                : "flex items-start gap-3 border-warn/25 bg-warn-dim px-4 py-3"
            }
          >
            {down ? (
              <CloudOff aria-hidden="true" className="mt-0.5 size-3.5 shrink-0 text-danger" />
            ) : (
              <TriangleAlert aria-hidden="true" className="mt-0.5 size-3.5 shrink-0 text-warn" />
            )}
            <div>
              <p className={down ? "text-[12px] font-semibold text-danger" : "text-[12px] font-semibold text-warn"}>
                {notice.feature} {down ? "is down" : "is degraded"}
              </p>
              <p className={down ? "mt-0.5 text-[11px] leading-relaxed text-danger/85" : "mt-0.5 text-[11px] leading-relaxed text-warn/85"}>
                {notice.message}
              </p>
            </div>
          </Deck>
        );
      })}

      {showCredit && credit.kind === "exhausted" ? (
        <Deck className="flex items-start gap-3 border-danger/25 bg-danger-dim px-4 py-3">
          <BatteryLow aria-hidden="true" className="mt-0.5 size-3.5 shrink-0 text-danger" />
          <div>
            <p className="text-[12px] font-semibold text-danger">You&apos;re out of credits</p>
            <p className="mt-0.5 text-[11px] leading-relaxed text-danger/85">
              AI answers and cloud transcription are paused.{" "}
              {credit.canBuyPacks ? (
                <>
                  <Link href="/dashboard/billing#credit-packs" className="underline underline-offset-2">
                    Add a Boost pack
                  </Link>{" "}
                  or{" "}
                  <Link href="/dashboard/billing#plans" className="underline underline-offset-2">
                    upgrade
                  </Link>
                </>
              ) : (
                <Link href="/dashboard/billing#plans" className="underline underline-offset-2">
                  Choose a plan
                </Link>
              )}
              .{credit.resetsAt ? ` Your monthly credits refill on ${formatDay(credit.resetsAt)}.` : ""}
            </p>
          </div>
        </Deck>
      ) : null}

      {showCredit && credit.kind === "low" ? (
        <Deck className="flex items-start gap-3 border-warn/25 bg-warn-dim px-4 py-3">
          <BatteryLow aria-hidden="true" className="mt-0.5 size-3.5 shrink-0 text-warn" />
          <div>
            <p className="text-[12px] font-semibold text-warn">
              {Math.round(credit.usedPct)}% of this month&apos;s credits used
            </p>
            <p className="mt-0.5 text-[11px] leading-relaxed text-warn/85">
              {credit.canBuyPacks ? (
                <>
                  <Link href="/dashboard/billing#credit-packs" className="underline underline-offset-2">
                    A Boost pack
                  </Link>{" "}
                  lasts 30 days and is only used once your allowance runs out.
                </>
              ) : (
                <>
                  <Link href="/dashboard/billing#plans" className="underline underline-offset-2">
                    A paid plan
                  </Link>{" "}
                  gives you more credits every month.
                </>
              )}
              {credit.resetsAt ? ` Allowance refills ${formatDay(credit.resetsAt)}.` : ""}
            </p>
          </div>
        </Deck>
      ) : null}
    </div>
  );
}
