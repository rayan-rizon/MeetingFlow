export interface RateLimiter {
  limit(options: { key: string }): Promise<{ success: boolean }>;
}

export interface SecurityBindings {
  AUTH_RATE_LIMITER: RateLimiter;
  AUTH_EMAIL_RATE_LIMITER: RateLimiter;
  BILLING_IP_RATE_LIMITER: RateLimiter;
  BILLING_RATE_LIMITER: RateLimiter;
  TURNSTILE_SITE_KEY: string;
  TURNSTILE_SECRET_KEY: string;
  CF_VERSION_METADATA: { id: string };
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

export function publicCacheTtl(request: Request) {
  const url = new URL(request.url);
  const headers = request.headers;
  if (request.method !== "GET" || url.hostname !== "www.meetingflowapp.com" ||
      url.search || !headers.get("accept")?.includes("text/html") ||
      headers.has("cookie") || headers.has("authorization") ||
      headers.has("rsc") || headers.has("next-router-state-tree") ||
      headers.has("next-router-prefetch") || headers.has("next-router-segment-prefetch") ||
      headers.has("x-nextjs-data") || headers.has("next-url") ||
      headers.has("range") || headers.has("next-action") ||
      /no-cache|no-store/i.test(headers.get("cache-control") ?? "")) return 0;
  return PUBLIC_TTL[url.pathname] ?? 0;
}

function privateResponse(response: Response, cacheStatus: string) {
  const result = new Response(response.body, response);
  result.headers.set("Cache-Control", PRIVATE_CACHE_CONTROL);
  result.headers.set("X-MF-Cache", cacheStatus);
  return result;
}

export async function handleEdgeRequest(
  request: Request,
  env: SecurityBindings,
  ctx: { waitUntil(promise: Promise<unknown>): void },
  origin: (request: Request) => Promise<Response>,
  cache: EdgeCache,
) {
  const pathname = new URL(request.url).pathname;
  const isAuth = /^\/api\/auth\/(signin|signup|reset)$/.test(pathname) || pathname === "/api/account/reset-password";
  const isBilling = /^\/api\/billing\/(checkout|portal|change)$/.test(pathname);
  if (request.method === "POST" && (isAuth || isBilling)) {
    if (!isSameOriginMutation(request)) return securityResponse("Request origin is not allowed.", 403);
    const ip = request.headers.get("cf-connecting-ip");
    if (!ip) return securityResponse("Request verification is temporarily unavailable.", 503);
    try {
      const limiter = isAuth ? env.AUTH_RATE_LIMITER : env.BILLING_IP_RATE_LIMITER;
      // One auth budget across modes: switching modes cannot multiply it.
      const { success } = await limiter.limit({ key: `${isAuth ? "auth" : "billing"}:${ip}` });
      if (!success) return securityResponse("Too many attempts. Please wait a minute and try again.", 429, 60);
    } catch {
      console.error("Cloudflare request rate limiter unavailable");
      return securityResponse("Request verification is temporarily unavailable. Please try again.", 503);
    }
  }

  const ttl = publicCacheTtl(request);
  if (!ttl || !env.CF_VERSION_METADATA?.id) {
    const response = await origin(request);
    return PUBLIC_TTL[pathname] || pathname.startsWith("/api/") || pathname.startsWith("/auth/") ||
      pathname.startsWith("/admin") || pathname.startsWith("/dashboard") || pathname.startsWith("/billing/") ||
      pathname === "/auth" || pathname === "/login" || pathname === "/sign-in" || pathname === "/reset-password"
      ? privateResponse(response, "BYPASS")
      : response;
  }

  // Preserve exact UA variation (download CTA and crawler metadata), isolate
  // deployments, and discard untrusted forwarding/Next headers before render.
  const keyUrl = new URL(request.url);
  keyUrl.pathname = `/__mf_public_cache/${env.CF_VERSION_METADATA.id}/${await digest(request.headers.get("user-agent") ?? "")}${keyUrl.pathname}`;
  const key = new Request(keyUrl);
  try {
    const hit = await cache.match(key);
    if (hit) return privateResponse(hit, "HIT");
  } catch {
    console.warn("Cloudflare public cache read failed");
  }
  const cleanRequest = new Request(request, {
    headers: {
      Accept: "text/html",
      "User-Agent": request.headers.get("user-agent") ?? "",
    },
  });
  const response = await origin(cleanRequest);
  if (response.status !== 200 || response.headers.has("set-cookie") ||
      !response.headers.get("content-type")?.includes("text/html") ||
      response.headers.get("vary") === "*") return privateResponse(response, "BYPASS");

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
