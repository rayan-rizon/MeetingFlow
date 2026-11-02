import { getPlanCatalogue } from "@/lib/plan-catalogue";
import { getReleases } from "@/lib/downloads";
import { formatMoney } from "@/lib/plans";
import type { PageContext } from "@/lib/seo-pages";

/**
 * Resolves the values the SEO pages quote (starting price, platform support)
 * from the same sources the rest of the site uses, so a price change in the
 * catalogue or a Windows launch updates every page without a copy edit.
 */
export async function getPageContext(): Promise<PageContext> {
  const catalogue = await getPlanCatalogue();
  const paid = catalogue.filter((plan) => plan.price_usd_cents > 0);
  const lowest = paid.length ? Math.min(...paid.map((plan) => plan.price_usd_cents)) : 0;
  const windowsLive = getReleases().some(
    (release) => release.id === "windows" && release.status === "live",
  );

  const plans = [...catalogue]
    .sort((a, b) => a.price_usd_cents - b.price_usd_cents)
    .map((plan) => ({
      id: plan.id,
      name: plan.name,
      cents: plan.price_usd_cents,
      dollars: formatMoney(plan.price_usd_cents),
      credits: plan.credit_limit,
    }));

  return {
    plans,
    startingPrice: formatMoney(lowest),
    platforms: windowsLive
      ? "macOS 14+ (Apple silicon) and Windows 10/11"
      : "macOS 14+ (Apple silicon); Windows is in development",
    platformsShort: windowsLive ? "macOS and Windows" : "macOS",
  };
}
