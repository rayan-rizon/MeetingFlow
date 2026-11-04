import type { PageContext } from "../../lib/seo-pages";
export const contentContext: PageContext = {
  startingPrice: "$14.99", platforms: "macOS 14+", platformsShort: "macOS",
  plans: [
    { id: "free", name: "Free", cents: 0, dollars: "$0", credits: 500 },
    { id: "starter", name: "Starter", cents: 1499, dollars: "$14.99", credits: 25000 },
  ],
};
export async function getPageContext() { return contentContext; }
export function notFound(): never { throw new Error("NEXT_NOT_FOUND"); }
