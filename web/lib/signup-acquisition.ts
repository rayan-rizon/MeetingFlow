export const ACQUISITION_COOKIE = "mf-signup-channel-v1";
export const CHANNEL_LABELS = {
  organic_search: "Organic search", paid_search: "Paid search",
  social: "Social media", paid_social: "Paid social", ai: "AI referral",
  email: "Email", referral: "Referral", display: "Display ads",
  affiliate: "Affiliate", other: "Other campaign", direct: "Direct",
  unknown: "Not captured",
} as const;
export type SignupChannel = keyof typeof CHANNEL_LABELS;
export function normalizeChannel(value: unknown): SignupChannel {
  return typeof value === "string" && Object.hasOwn(CHANNEL_LABELS, value) ? value as SignupChannel : "unknown";
}
export function channelFromCookie(raw: string | null): SignupChannel {
  return normalizeChannel(raw?.split(";").map((part) => part.trim()).find((part) => part.startsWith(`${ACQUISITION_COOKIE}=`))?.slice(ACQUISITION_COOKIE.length + 1));
}
const matchesHost = (host: string, domains: string[]) => domains.some((domain) => host === domain || host.endsWith(`.${domain}`));
export function classifySignupChannel(href: string, referrer: string): SignupChannel {
  const url = new URL(href);
  const medium = (url.searchParams.get("utm_medium") ?? "").toLowerCase();
  const source = (url.searchParams.get("utm_source") ?? "").toLowerCase();
  const social = /^(facebook|fb|instagram|ig|linkedin|twitter|x|tiktok|youtube|reddit|pinterest)(\.com)?$/.test(source);
  if (/^(email|e-mail|newsletter)$/.test(medium)) return "email";
  if (/^(paid_social|social_paid|paidsocial)$/.test(medium)) return "paid_social";
  if (/^(cpc|ppc|paidsearch|paid_search|sem)$/.test(medium)) return social ? "paid_social" : "paid_search";
  if (url.searchParams.has("gclid") || url.searchParams.has("msclkid") || url.searchParams.has("wbraid") || url.searchParams.has("gbraid")) return "paid_search";
  if (/^(display|banner|cpm)$/.test(medium)) return "display";
  if (/^(affiliate|affiliates)$/.test(medium)) return "affiliate";
  if (/^(ai|ai_referral)$/.test(medium) || /^(chatgpt|openai|perplexity|claude|gemini|copilot)(\.ai|\.com)?$/.test(source)) return "ai";
  if (/^(social|social_media|social-network|organic_social)$/.test(medium) || social || url.searchParams.has("fbclid")) return "social";
  if (/^(organic|organic_search)$/.test(medium)) return "organic_search";
  if (medium === "referral") return "referral";
  if (source || medium || url.searchParams.has("utm_campaign")) return "other";
  if (!referrer) return "direct";
  try {
    const host = new URL(referrer).hostname.toLowerCase();
    if (host === url.hostname || matchesHost(host, ["meetingflowapp.com", "accounts.google.com", "login.microsoftonline.com", "appleid.apple.com"])) return "unknown";
    if (matchesHost(host, ["chatgpt.com", "chat.openai.com", "perplexity.ai", "claude.ai", "gemini.google.com", "copilot.microsoft.com"])) return "ai";
    if (matchesHost(host, ["facebook.com", "instagram.com", "linkedin.com", "twitter.com", "x.com", "t.co", "tiktok.com", "youtube.com", "reddit.com", "pinterest.com", "lnkd.in"])) return "social";
    if (matchesHost(host, ["mail.google.com", "outlook.live.com", "outlook.office.com", "mail.yahoo.com"])) return "email";
    if (/^(www\.)?google\.(com|[a-z]{2}|co\.[a-z]{2}|com\.[a-z]{2})$/.test(host) || matchesHost(host, ["bing.com", "duckduckgo.com", "search.yahoo.com", "search.brave.com", "baidu.com", "yandex.com"])) return "organic_search";
    return "referral";
  } catch { return "unknown"; }
}
export function countryIdentity(raw: string | null) {
  const code = raw?.trim().toUpperCase() ?? "";
  if (!/^[A-Z]{2}$/.test(code) || ["XX", "T1", "ZZ"].includes(code)) return null;
  const name = new Intl.DisplayNames(["en"], { type: "region" }).of(code);
  if (!name || name === code) return null;
  return { code, name, flag: [...code].map((letter) => String.fromCodePoint(127397 + letter.charCodeAt(0))).join("") };
}
