import type { Metadata } from "next";
import { BadgePercent } from "lucide-react";
import {
  DataTable,
  EmptyState,
  Panel,
  SectionHeader,
  StatusPill,
  Td,
} from "@/components/ui/primitives";
import { formatDate } from "@/lib/account";
import { requireAdmin } from "@/lib/admin";
import { createClient } from "@/lib/supabase/server";
import { CreatePromoForm, TogglePromoButton } from "./promo-forms";

export const metadata: Metadata = { title: "Promo codes" };
export const dynamic = "force-dynamic";

type PromoCode = {
  id: string;
  code: string;
  discount_percent: number | null;
  valid_from: string | null;
  valid_until: string | null;
  max_redemptions: number | null;
  current_redemptions: number | null;
  is_active: boolean | null;
};

/** A code can be inactive for three different reasons; say which one. */
function statusOf(code: PromoCode): { tone: "ok" | "neutral" | "warn" | "danger"; label: string } {
  if (!code.is_active) return { tone: "neutral", label: "disabled" };
  if (code.valid_until && new Date(code.valid_until) < new Date()) {
    return { tone: "danger", label: "expired" };
  }
  if (
    code.max_redemptions &&
    (code.current_redemptions ?? 0) >= code.max_redemptions
  ) {
    return { tone: "warn", label: "used up" };
  }
  return { tone: "ok", label: "live" };
}

export default async function AdminPromoCodesPage() {
  const session = await requireAdmin();
  const readOnly = session.role !== "admin";

  const supabase = await createClient();
  const { data } = await supabase
    .from("promo_codes")
    .select(
      "id,code,discount_percent,valid_from,valid_until,max_redemptions,current_redemptions,is_active",
    )
    .order("created_at", { ascending: false });

  const codes = (data ?? []) as PromoCode[];

  return (
    <div className="space-y-5">
      <SectionHeader
        eyebrow="Growth"
        title="Promo codes"
        description="Codes discount the first subscription payment in Stripe Checkout. Disable rather than delete so redemption history stays intact."
      />

      <CreatePromoForm readOnly={readOnly} />

      <Panel className="overflow-hidden p-0">
        {codes.length === 0 ? (
          <div className="p-5">
            <EmptyState
              icon={BadgePercent}
              title="No promo codes yet"
              description="Create one above. It becomes usable at checkout immediately."
            />
          </div>
        ) : (
          <DataTable
            columns={[
              { key: "code", label: "Code" },
              { key: "discount", label: "Discount", align: "right" },
              { key: "redemptions", label: "Redeemed", align: "right" },
              { key: "expires", label: "Expires", align: "right" },
              { key: "status", label: "Status", align: "right" },
              { key: "action", label: "", align: "right" },
            ]}
          >
            {codes.map((code) => {
              const status = statusOf(code);
              return (
                <tr key={code.id} className="transition-colors hover:bg-white/[0.02]">
                  <Td className="font-mono text-[13px] font-semibold text-ink">
                    {code.code}
                  </Td>
                  <Td align="right" className="tabular">
                    {code.discount_percent ?? 0}%
                  </Td>
                  <Td align="right" className="tabular">
                    {code.current_redemptions ?? 0}
                    <span className="text-ink-faint">
                      /{code.max_redemptions ?? "∞"}
                    </span>
                  </Td>
                  <Td align="right">
                    {code.valid_until ? formatDate(code.valid_until) : "never"}
                  </Td>
                  <Td align="right">
                    <StatusPill tone={status.tone}>{status.label}</StatusPill>
                  </Td>
                  <Td align="right">
                    <span className="flex justify-end">
                      <TogglePromoButton
                        id={code.id}
                        isActive={Boolean(code.is_active)}
                        disabled={readOnly}
                      />
                    </span>
                  </Td>
                </tr>
              );
            })}
          </DataTable>
        )}
      </Panel>
    </div>
  );
}
