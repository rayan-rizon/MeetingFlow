import { headers } from "next/headers";
import type { Currency } from "@/lib/plans";

export type { Currency };

/**
 * Which countries are billed in a local currency instead of USD.
 *
 * Adding a row here is the only step needed to open a new local price, as long
 * as the matching `price_*_cents` columns and Stripe price ids exist.
 */
const LOCAL_CURRENCY: Readonly<Record<string, Currency>> = {
  BD: "BDT",
};

export function currencyForCountry(country: string | null | undefined): Currency {
  if (!country) return "USD";
  return LOCAL_CURRENCY[country.trim().toUpperCase()] ?? "USD";
}

/**
 * The header the hosting platform stamps with the caller's geo-IP country.
 *
 * This has to name exactly one header, and it has to be one the platform
 * *overwrites* rather than forwards: Vercel replaces every `x-vercel-*` header
 * on an inbound request, so a client cannot claim to be in Bangladesh by
 * sending one. `cf-ipcountry` has the same property behind Cloudflare and none
 * of it anywhere else — which is why it is opt-in through the env var rather
 * than a hardcoded fallback. Trusting both unconditionally would mean a
 * Vercel deployment happily accepting a forged `cf-ipcountry`.
 */
const GEO_HEADER = (process.env.GEO_COUNTRY_HEADER ?? "x-vercel-ip-country").toLowerCase();

/**
 * The caller's country as the edge saw it, or `null` when the platform did not
 * report one (local development, a self-hosted origin, a preview without geo).
 *
 * `null` means "unknown", never "US" — the difference matters, because callers
 * fall back to the stored profile value rather than silently repricing someone
 * whose country simply was not measurable on this request.
 */
export async function requestCountry(): Promise<string | null> {
  // A local override so the BDT path is testable without a VPN or a deploy.
  // Only read outside production so it can never weaken the real check.
  if (process.env.NODE_ENV !== "production" && process.env.DEV_GEO_COUNTRY) {
    return process.env.DEV_GEO_COUNTRY.trim().toUpperCase();
  }

  const value = (await headers()).get(GEO_HEADER);
  if (!value) return null;

  const country = value.trim().toUpperCase();
  // Vercel uses "XX" for addresses it cannot place.
  if (!/^[A-Z]{2}$/.test(country) || country === "XX") return null;
  return country;
}

/** Country and currency in one call — the shape every caller actually wants. */
export async function requestRegion(): Promise<{
  country: string | null;
  currency: Currency;
}> {
  const country = await requestCountry();
  return { country, currency: currencyForCountry(country) };
}

/**
 * Shared secret proving a `create-checkout` call came from this server rather
 * than straight from a browser or the desktop app.
 *
 * The edge function is reachable by anyone holding a user JWT, so it cannot
 * trust a country header from its caller. When this secret is configured on
 * both sides, the web checkout can hand the edge function the geo-IP country
 * Vercel measured; without it the edge function falls back to what is already
 * stored on the profile.
 */
export function geoForwardHeaders(country: string | null): Record<string, string> {
  const secret = process.env.GEO_FORWARD_SECRET;
  if (!secret || !country) return {};
  return { "x-mf-geo-country": country, "x-mf-geo-token": secret };
}
