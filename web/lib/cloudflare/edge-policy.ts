export interface RateLimiter {
  limit(options: { key: string; }): Promise<{ success: boolean; }>;
}

export interface SecurityBindings {
  AUTH_RATE_LIMITER: RateLimiter;
  AUTH_EMAIL_RATE_LIMITER: RateLimiter;
  BILLING_IP_RATE_LIMITER: RateLimiter;
  BILLING_RATE_LIMITER: RateLimiter;
  TURNSTILE_SITE_KEY: string;
  TURNSTILE_SECRET_KEY: string;
  CF_VERSION_METADATA: { id: string; };
}

export interface EdgeCache {
  match(request: Request): Promise<Response | undefined>;
  put(request: Request, response: Response): Promise<void>;
}

// Deliberate allowlist. Pricing, account pages and every API remain live.
// The homepage's public plan teaser may be at most 30 seconds old; checkout
// always uses the authoritative backend price. Documentation gets five minutes.
const PUBLIC_TTL: Record<string, number> = {
  "/": 30,
  "/help": 300,
  "/changelog": 300,
  "/security": 300,
  "/privacy": 300,
  "/terms": 300,
  "/refunds": 300,
};

export const PRIVATE_CACHE_CONTROL = "private, no-store, max-age=0";

export function securityResponse(error: string, status: number, retryAfter?: number) {
  return Response.json({ error }, {
    status,
    headers: {
      "Cache-Control": PRIVATE_CACHE_CONTROL,
      "X-Content-Type-Options": "nosniff",
      ...(retryAfter ? { "Retry-After": String(retryAfter) } : {}),
    },
  });
}

export function isSameOriginMutation(request: Request) {
  const origin = request.headers.get("origin");
  // Mutations are browser-only endpoints. Missing Origin is also rejected.
  return origin === new URL(request.url).origin &&
    request.headers.get("sec-fetch-site") !== "cross-site";
}

export async function digest(value: string) {
  const bytes = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return Array.from(new Uint8Array(bytes), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

const PRIVATE_REQUEST_HEADERS = [
  "cookie", "authorization", "rsc", "next-router-state-tree",
  "next-router-prefetch", "next-router-segment-prefetch", "x-nextjs-data",
  "next-url", "range", "next-action",
];

function isPublicHtmlRequest(request: Request) {
  const url = new URL(request.url);
  return request.method === "GET" && url.hostname === "www.meetingflowapp.com" &&
    !url.search && Boolean(request.headers.get("accept")?.includes("text/html"));
}

export function publicCacheTtl(request: Request) {
  if (!isPublicHtmlRequest(request)) return 0;
  if (PRIVATE_REQUEST_HEADERS.some((header) => request.headers.has(header))) return 0;
  if (/no-cache|no-store/i.test(request.headers.get("cache-control") ?? "")) return 0;
  return PUBLIC_TTL[new URL(request.url).pathname] ?? 0;
}

function privateResponse(response: Response, cacheStatus: string) {
  const result = new Response(response.body, response);
  result.headers.set("Cache-Control", PRIVATE_CACHE_CONTROL);
  result.headers.set("X-MF-Cache", cacheStatus);
  return result;
}

type EdgeOrigin = (request: Request) => Promise<Response>;
type EdgeContext = { waitUntil(promise: Promise<unknown>): void; };

function mutationBudget(request: Request): "auth" | "billing" | undefined {
  if (request.method !== "POST") return;
  const pathname = new URL(request.url).pathname;
  if (/^\/api\/auth\/(signin|signup|reset)$/.test(pathname)) return "auth";
  if (pathname === "/api/account/reset-password" || pathname === "/api/account/delete") return "auth";
  if (/^\/api\/billing\/(checkout|portal|change)$/.test(pathname)) return "billing";
}

async function verifyMutation(request: Request, env: SecurityBindings) {
  const budget = mutationBudget(request);
  if (!budget) return;
  if (!isSameOriginMutation(request)) return securityResponse("Request origin is not allowed.", 403);
  const ip = request.headers.get("cf-connecting-ip");
  if (!ip) return securityResponse("Request verification is temporarily unavailable.", 503);
  try {
    const limiter = budget === "auth" ? env.AUTH_RATE_LIMITER : env.BILLING_IP_RATE_LIMITER;
    // One auth budget across modes: switching modes cannot multiply it.
    const { success } = await limiter.limit({ key: `${budget}:${ip}` });
    if (!success) return securityResponse("Too many attempts. Please wait a minute and try again.", 429, 60);
  } catch {
    console.error("Cloudflare request rate limiter unavailable");
    return securityResponse("Request verification is temporarily unavailable. Please try again.", 503);
  }
}

function needsPrivateResponse(pathname: string) {
  if (PUBLIC_TTL[pathname]) return true;
  if (["/api/", "/auth/", "/admin", "/dashboard", "/billing/"].some((prefix) => pathname.startsWith(prefix))) return true;
  return ["/auth", "/login", "/sign-in", "/reset-password"].includes(pathname);
}

function canStoreResponse(response: Response) {
  return response.status === 200 && !response.headers.has("set-cookie") &&
    Boolean(response.headers.get("content-type")?.includes("text/html")) &&
    response.headers.get("vary") !== "*";
}

async function readPublicCache(cache: EdgeCache, key: Request) {
  try {
    return await cache.match(key);
  } catch {
    console.warn("Cloudflare public cache read failed");
  }
}

async function servePublicHtml({ request, version, ctx, origin, cache, ttl }: {
  request: Request;
  version: string;
  ctx: EdgeContext;
  origin: EdgeOrigin;
  cache: EdgeCache;
  ttl: number;
}) {
  // Preserve exact UA variation (download CTA and crawler metadata), isolate
  // deployments, and discard untrusted forwarding/Next headers before render.
  const keyUrl = new URL(request.url);
  keyUrl.pathname = `/__mf_public_cache/${version}/${await digest(request.headers.get("user-agent") ?? "")}${keyUrl.pathname}`;
  const key = new Request(keyUrl);
  const hit = await readPublicCache(cache, key);
  if (hit) return privateResponse(hit, "HIT");
  const cleanRequest = new Request(request, {
    headers: {
      Accept: "text/html",
      "User-Agent": request.headers.get("user-agent") ?? "",
    },
  });
  const response = await origin(cleanRequest);
  if (!canStoreResponse(response)) return privateResponse(response, "BYPASS");

  const stored = new Response(response.clone().body, response);
  stored.headers.set("Cache-Control", `public, max-age=${ttl}`);
  stored.headers.delete("CDN-Cache-Control");
  stored.headers.delete("Cloudflare-CDN-Cache-Control");
  // RSC variants never enter this cache; only the exact UA varies HTML.
  stored.headers.set("Vary", "User-Agent");
  ctx.waitUntil(cache.put(key, stored).catch(() => {
    console.warn("Cloudflare public cache write failed");
  }));
  // Edge storage has its own TTL. Browsers and intermediary caches must not
  // retain this HTML across a subsequent sign-in or sign-out.
  return privateResponse(response, "MISS");
}

export async function handleEdgeRequest(
  request: Request,
  env: SecurityBindings,
  ctx: EdgeContext,
  origin: EdgeOrigin,
  cache: EdgeCache,
) {
  const denied = await verifyMutation(request, env);
  if (denied) return denied;
  const ttl = publicCacheTtl(request);
  const version = env.CF_VERSION_METADATA?.id;
  if (ttl && version) return servePublicHtml({ request, version, ctx, origin, cache, ttl });

  const response = await origin(request);
  return needsPrivateResponse(new URL(request.url).pathname)
    ? privateResponse(response, "BYPASS")
    : response;
}
