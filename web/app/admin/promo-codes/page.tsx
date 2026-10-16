import type { Metadata } from "next";
import { BadgePercent } from "lucide-react";
import {
  Blank,
  Cell,
  Chip,
  Deck,
  DeckHeader,
  Grid,
  NUM,
  PageHead,
  Rail,
  RailCell,
  Row,
  type SignalTone,
  Tip,
  ago,
  money,
  num,
  pct,
} from "@/components/console/kit";
import { formatDate } from "@/lib/account";
import { getPromoPerformance, withAdmin } from "@/lib/admin";
import { createClient } from "@/lib/supabase/server";
import { requireSupabaseData } from "@/lib/supabase/result";
import { cn } from "@/lib/utils";
import { CreatePromoForm, DeletePromoButton, TogglePromoButton } from "./promo-forms";

export const metadata: Metadata = { title: "Promo codes" };
export const dynamic = "force-dynamic";

type PromoCode = {
  id: string;
  code: string;
  discount_percent: number | null;
  discount_fixed_usd_cents: number | null;
  valid_from: string | null;
  valid_until: string | null;
  max_redemptions: number | null;
  current_redemptions: number | null;
  is_active: boolean | null;
};

/** A code can be unusable for four different reasons; say which one. */
function statusOf(code: PromoCode): { tone: SignalTone; label: string } {
  if (!code.is_active) return { tone: "idle", label: "disabled" };
  if (code.valid_until && new Date(code.valid_until) < new Date()) {
    return { tone: "danger", label: "expired" };
  }
  if (code.valid_from && new Date(code.valid_from) > new Date()) {
    return { tone: "info", label: "scheduled" };
  }
  if (
    code.max_redemptions &&
    (code.current_redemptions ?? 0) >= code.max_redemptions
  ) {
    return { tone: "warn", label: "used up" };
  }
  return { tone: "ok", label: "live" };
}

/**
 * Codes lapsing inside a week.
 *
 * Lives outside the component because reading the clock during render is
 * neither pure nor necessary — this is a property of the list, not of the
 * render pass.
 */
function expiringWithinAWeek(codes: PromoCode[]): number {
  const now = Date.now();
  const horizon = now + 7 * 24 * 60 * 60 * 1000;
  return codes.filter((code) => {
    if (!code.is_active || !code.valid_until) return false;
    const until = new Date(code.valid_until).getTime();
    return until > now && until < horizon;
  }).length;
}

function discountOf(code: PromoCode): string {
  if (code.discount_percent) return `${code.discount_percent}%`;
  if (code.discount_fixed_usd_cents) {
    return money(code.discount_fixed_usd_cents);
  }
  return "—";
}

export default async function AdminPromoCodesPage() {
  const supabase = await createClient();
  const [session, [codesResult, performance]] = await withAdmin(() => Promise.all([
    supabase
      .from("promo_codes")
      .select(
        "id,code,discount_percent,discount_fixed_usd_cents,valid_from,valid_until,max_redemptions,current_redemptions,is_active",
      )
      .order("created_at", { ascending: false }),
    getPromoPerformance(),
  ]));
  const readOnly = session.role !== "admin";

  const codes = (requireSupabaseData(codesResult, "load admin promo codes") ??
    []) as PromoCode[];
  const perf = new Map(performance.map((row) => [row.code, row]));

  const live = codes.filter((code) => statusOf(code).label === "live");
  const redemptions = codes.reduce(
    (sum, code) => sum + (code.current_redemptions ?? 0),
    0,
  );
  const attributedMrr = performance.reduce(
    (sum, row) => sum + Number(row.revenue_cents),
    0,
  );
  const expiringSoon = expiringWithinAWeek(codes);

  return (
    <div className="space-y-4">
      <PageHead
        title="Promo codes"
        description="Codes discount the first subscription payment in Stripe Checkout. Unused codes can be deleted; redeemed ones can only be disabled, so their history stays."
      />

      <Rail className="lg:grid-cols-4">
        <RailCell
          label="Live codes"
          value={num(live.length)}
          tone={live.length === 0 && codes.length > 0 ? "warn" : undefined}
          sub={`${codes.length} total · ${expiringSoon} expiring within 7 days`}
          tip="A code is live when it is enabled, inside its validity window, and has redemptions left."
        />
        <RailCell
          label="Redemptions"
          value={num(redemptions)}
          sub={
            codes.length > 0
              ? `${num(redemptions / codes.length, 1)} per code on average`
              : "no codes yet"
          }
          tip="Total times any code has been applied at checkout."
        />
        <RailCell
          label="Attributed USD list MRR"
          value={money(attributedMrr)}
          sub="From accounts that redeemed a code"
          tip="USD list-price equivalent of plans currently held by accounts that redeemed a promo code. This is a tier-comparison value, not local-currency accounting revenue."
        />
        <RailCell
          label="Never redeemed"
          value={num(performance.filter((row) => row.redemptions === 0).length)}
          tone={
            performance.filter((row) => row.redemptions === 0).length > 0
              ? "warn"
              : undefined
          }
          sub="Codes that have not converted once"
          tip="A code with zero redemptions is either not being distributed or not compelling. Both are worth knowing."
        />
      </Rail>

      <CreatePromoForm readOnly={readOnly} />

      <Deck className="overflow-hidden">
        <DeckHeader label="Catalogue" title="Every code" note="Newest first." />
        {codes.length === 0 ? (
          <Blank icon={BadgePercent} title="No promo codes yet">
            Create one above. It becomes usable at checkout immediately.
          </Blank>
        ) : (
          <Grid
            minWidth={820}
            columns={[
              { key: "code", label: "Code" },
              { key: "discount", label: "Discount", align: "right" },
              { key: "redemptions", label: "Redeemed", align: "right" },
              { key: "rate", label: "Take-up", align: "right" },
              { key: "mrr", label: "USD list MRR", align: "right" },
              { key: "last", label: "Last used", align: "right" },
              { key: "expires", label: "Expires", align: "right" },
              { key: "status", label: "Status", align: "right" },
              { key: "action", label: "", align: "right" },
            ]}
          >
            {codes.map((code) => {
              const status = statusOf(code);
              const stats = perf.get(code.code);
              const used = code.current_redemptions ?? 0;
              const takeUp =
                code.max_redemptions && code.max_redemptions > 0
                  ? (used / code.max_redemptions) * 100
                  : null;

              return (
                <Row key={code.id}>
                  <Cell className={cn(NUM, "font-semibold text-ink")}>
                    {code.code}
                  </Cell>
                  <Cell align="right" className={NUM}>
                    {discountOf(code)}
                  </Cell>
                  <Cell align="right" className={NUM}>
                    {used}
                    <span className="text-ink-faint">
                      /{code.max_redemptions ?? "∞"}
                    </span>
                  </Cell>
                  <Cell align="right">
                    {takeUp === null ? (
                      <span className={cn(NUM, "text-ink-faint")}>—</span>
                    ) : (
                      <span className="flex items-center justify-end gap-2">
                        <span className="hidden h-1 w-10 overflow-hidden rounded-full bg-white/[0.07] sm:block">
                          <span
                            className="block h-full rounded-full bg-white/40"
                            style={{ width: `${Math.min(takeUp, 100)}%` }}
                          />
                        </span>
                        <span className={cn(NUM, "w-9 text-right")}>
                          {pct(takeUp)}
                        </span>
                      </span>
                    )}
                  </Cell>
                  <Cell align="right" className={cn(NUM, "text-ink")}>
                    {stats && Number(stats.revenue_cents) > 0
                      ? money(Number(stats.revenue_cents))
                      : "—"}
                  </Cell>
                  <Cell align="right" className={cn(NUM, "text-ink-faint")}>
                    {stats?.last_redeemed ? ago(stats.last_redeemed) : "never"}
                  </Cell>
                  <Cell align="right" className={NUM}>
                    {code.valid_until ? formatDate(code.valid_until) : "never"}
                  </Cell>
                  <Cell align="right">
                    <span className="flex justify-end">
                      {code.valid_from &&
                      new Date(code.valid_from) > new Date() ? (
                        <Tip content={`Starts ${formatDate(code.valid_from)}`}>
                          <Chip tone={status.tone}>{status.label}</Chip>
                        </Tip>
                      ) : (
                        <Chip tone={status.tone}>{status.label}</Chip>
                      )}
                    </span>
                  </Cell>
                  <Cell align="right">
                    <span className="flex items-start justify-end gap-1.5">
                      <TogglePromoButton
                        id={code.id}
                        isActive={Boolean(code.is_active)}
                        disabled={readOnly}
                      />
                      {!readOnly && used === 0 ? (
                        <DeletePromoButton id={code.id} code={code.code} />
                      ) : null}
                    </span>
                  </Cell>
                </Row>
              );
            })}
          </Grid>
        )}
      </Deck>
    </div>
  );
}
