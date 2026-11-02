import { absoluteUrl, appConfig } from "@/lib/config";
import { formatMeetingTime } from "@/lib/credit-runway";
import { ALL_PLAN_COPY, annualTotalCents, formatMoney } from "@/lib/plans";
import { getPlanCatalogue } from "@/lib/plan-catalogue";

export const revalidate = 3600;

/** Pricing as plain markdown, so an AI agent can read it without rendering the page. */
export async function GET() {
  const catalogue = await getPlanCatalogue();
  const sections = catalogue.map((plan) => {
    const copy = ALL_PLAN_COPY.find((c) => c.id === plan.id);
    const included = (copy?.features ?? []).filter((f) => f.included).map((f) => `  - ${f.label}`);
    const price =
      plan.price_usd_cents === 0
        ? "$0"
        : `${formatMoney(plan.price_usd_cents)}/month, or ${formatMoney(
            annualTotalCents(plan.price_usd_cents, plan.price_usd_annual_cents),
          )}/year`;
    return [
      `## ${plan.name}`,
      `- Price: ${price}`,
      `- Credits: ${plan.credit_limit.toLocaleString("en-US")} a month, about ${formatMeetingTime(plan.credit_limit)} of live meeting help with Smart Saver transcription`,
      `- Included:`,
      ...included,
    ].join("\n");
  });

  const body = `# Pricing: ${appConfig.name}

All prices are in US dollars. Credits reset each billing cycle and do not roll over. The stealth overlay (hidden from screen sharing and recordings) is included on every plan, free included. Full page: ${absoluteUrl("/pricing")}

${sections.join("\n\n")}
`;

  return new Response(body, {
    headers: { "content-type": "text/markdown; charset=utf-8", "cache-control": "public, max-age=3600" },
  });
}
