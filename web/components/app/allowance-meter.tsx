import { Clock } from "lucide-react";
import { formatMeetingTime } from "@/lib/credit-runway";
import { cn } from "@/lib/utils";

/**
 * Credits as the headline and the meeting time they buy underneath. No bar: a
 * filled bar read as "how much is used" rather than "how much you get". Shared by the plan, pricing and Credit Boost cards.
 */
export function AllowanceMeter({
  credits,
  aside,
  highlight = false,
  className,
}: {
  credits: number;
  /** Small trailing fact on the headline row, e.g. saved profiles. */
  aside?: React.ReactNode;
  highlight?: boolean;
  className?: string;
}) {
  const unlimited = credits < 0;
  return (
    <div className={cn("rounded-xl border border-white/[0.06] bg-white/[0.025] px-3.5 py-3 [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:shadow-xs", className)}>
      <div className="flex items-baseline justify-between gap-3">
        <p className="flex items-baseline gap-1.5">
          <span className="tabular text-[26px] font-bold leading-none tracking-[-0.02em] text-white [html[data-theme=light]_&]:text-[#171717]">
            {unlimited ? "Unlimited" : credits.toLocaleString()}
          </span>
          {!unlimited && <span className="text-[12.5px] font-medium text-ink-tertiary">credits</span>}
        </p>
        {aside ? <span className="text-[12px] text-ink-tertiary">{aside}</span> : null}
      </div>
      {!unlimited && (
        <p className="tabular mt-2 flex items-center gap-1.5 text-[12.5px] text-ink-secondary">
          <Clock className={cn("size-3.5", highlight ? "text-brand-300" : "text-ink-tertiary")} aria-hidden="true" />
          About <span className="font-semibold text-white [html[data-theme=light]_&]:text-[#171717]">{formatMeetingTime(credits)}</span> of meetings
        </p>
      )}
    </div>
  );
}
