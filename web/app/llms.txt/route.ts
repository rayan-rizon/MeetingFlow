import { absoluteUrl, appConfig } from "@/lib/config";
import { comparePages } from "@/lib/compare-pages";
import { getPageContext } from "@/lib/seo-context";
import { COMPARE_REVIEWED_LABEL } from "@/lib/seo-pages";

export const revalidate = 3600;

/**
 * A plain-text map of the site for AI assistants (llmstxt.org). Built from the
 * same sources as the pages, so a price or platform change reaches it without
 * a copy edit.
 */
export async function GET() {
  const ctx = await getPageContext();
  const comparisons = comparePages(ctx)
    .map((page) => `- [Meeting Flow vs ${page.name}](${absoluteUrl(page.path)}): ${page.blurb}`)
    .join("\n");

  const body = `# ${appConfig.name}

> Real-time AI assistant for job interviews, sales calls and client calls. It listens to the call, shows live answers in a private overlay that is hidden from screen sharing on every plan (free included), and writes a report afterwards. No bot joins the call. Runs on ${ctx.platforms}. Paid plans start at ${ctx.startingPrice}/mo; there is a free plan.

## Product
- [Pricing](${absoluteUrl("/pricing")}): plans, credits and refund terms. Machine-readable copy: ${absoluteUrl("/pricing.md")}
- [AI interview assistant](${absoluteUrl("/ai-interview-assistant")}): live answers for job interviews
- [Interview copilot](${absoluteUrl("/interview-copilot")}): overlay, screen capture and coding help
- [Freelance client calls](${absoluteUrl("/freelance-client-calls")}): proposals, scopes and pricing questions on calls
- [Security](${absoluteUrl("/security")}): what is stored, and on-device transcription
- [Download](${absoluteUrl("/download")}): macOS and Windows status
- [Help center](${absoluteUrl("/help")}): searchable fixes for permissions, transcription, credits and privacy

## Comparisons (competitor facts read on ${COMPARE_REVIEWED_LABEL} from each vendor's public pages)
- [All alternatives compared](${absoluteUrl("/compare")}): price, free plan, hidden overlay and platforms side by side
${comparisons}
`;

  return new Response(body, {
    headers: { "content-type": "text/plain; charset=utf-8", "cache-control": "public, max-age=3600" },
  });
}
