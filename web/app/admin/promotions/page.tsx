import type { Metadata } from "next";
import { Megaphone } from "lucide-react";
import { Blank, Cell, Chip, Deck, DeckHeader, Grid, NUM, PageHead, Row, type SignalTone } from "@/components/console/kit";
import { formatDate } from "@/lib/account";
import { withAdmin } from "@/lib/admin";
import { createClient } from "@/lib/supabase/server";
import { requireSupabaseData } from "@/lib/supabase/result";
import { cn } from "@/lib/utils";
import { CreatePromotionForm, DeletePromotionButton, TogglePromotionButton } from "./promotion-forms";

export const metadata: Metadata = { title: "Offers" };
export const dynamic = "force-dynamic";

type Promotion = {
  id: string;
  style: "strip" | "toast";
  title: string;
  cta_url: string | null;
  starts_at: string;
  ends_at: string;
  platform: string;
  audience: string;
  priority: number;
  is_active: boolean;
};

/**
 * Live means the apps are being handed this offer right now. Reads the clock
 * outside the component so rendering stays pure.
 */
function withStatus(offers: Promotion[]): Array<Promotion & { status: { tone: SignalTone; label: string } }> {
  const now = Date.now();
  return offers.map((offer) => {
    let status: { tone: SignalTone; label: string } = { tone: "ok", label: "live" };
    if (!offer.is_active) status = { tone: "idle", label: "off" };
    else if (new Date(offer.ends_at).getTime() <= now) status = { tone: "danger", label: "ended" };
    else if (new Date(offer.starts_at).getTime() > now) status = { tone: "info", label: "scheduled" };
    return { ...offer, status };
  });
}

export default async function AdminPromotionsPage() {
  const supabase = await createClient();
  const [session, result] = await withAdmin(async () =>
    supabase
      .from("app_promotions")
      .select("id,style,title,cta_url,starts_at,ends_at,platform,audience,priority,is_active")
      .order("ends_at", { ascending: false })
      .limit(200),
  );
  const readOnly = session.role !== "admin";
  const offers = withStatus((requireSupabaseData(result, "load app offers") ?? []) as Promotion[]);

  return (
    <div className="space-y-4">
      <PageHead
        title="Offers"
        description="A banner or corner card shown inside the app. It appears while it is switched on and inside its time window, and disappears by itself when it ends."
      />

      <CreatePromotionForm readOnly={readOnly} />

      <Deck className="overflow-hidden">
        <DeckHeader label="All offers" title="Latest first" note="Apps check every 15 minutes. An ended offer is hidden by the server and by the app's own clock." />
        {offers.length === 0 ? (
          <Blank icon={Megaphone} title="No offers yet">
            Create one above. Nothing is shown in the app until you do.
          </Blank>
        ) : (
          <Grid
            minWidth={900}
            columns={[
              { key: "title", label: "Offer" },
              { key: "where", label: "Where" },
              { key: "who", label: "Who" },
              { key: "window", label: "Runs (UTC)", align: "right" },
              { key: "status", label: "Status", align: "right" },
              { key: "action", label: "", align: "right" },
            ]}
          >
            {offers.map((offer) => {
              const { status } = offer;
              return (
                <Row key={offer.id}>
                  <Cell className="font-semibold text-ink">{offer.title}</Cell>
                  <Cell className={NUM}>{offer.style === "strip" ? "Top strip" : "Corner card"}</Cell>
                  <Cell className={cn(NUM, "text-ink-faint")}>
                    {offer.platform} · {offer.audience}
                  </Cell>
                  <Cell align="right" className={NUM}>
                    {formatDate(offer.starts_at)} → {formatDate(offer.ends_at)}
                  </Cell>
                  <Cell align="right">
                    <span className="flex justify-end">
                      <Chip tone={status.tone}>{status.label}</Chip>
                    </span>
                  </Cell>
                  <Cell align="right">
                    <span className="flex items-start justify-end gap-1.5">
                      <TogglePromotionButton id={offer.id} isActive={offer.is_active} disabled={readOnly} />
                      {!readOnly ? <DeletePromotionButton id={offer.id} title={offer.title} /> : null}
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
