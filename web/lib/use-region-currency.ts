"use client";

import { useEffect, useState } from "react";

export type Currency = "USD" | "BDT";

/**
 * Currency is location-based, not a visitor choice: Bangladesh sees taka at a
 * lower local price, everyone else sees USD. Used by every price on the site
 * (landing teaser, /pricing, dashboard billing) so a visitor never sees one
 * currency on one page and a different one on the next.
 *
 * The timezone check answers instantly for the common case; the geo endpoint
 * (reading Vercel's `x-vercel-ip-country` header) is the fallback for anyone
 * whose clock is set elsewhere. Resolved asynchronously on purpose — reading
 * Intl during render would diverge from the server-rendered markup and trip
 * hydration.
 */
export function useRegionCurrency(): Currency {
  const [currency, setCurrency] = useState<Currency>("USD");

  useEffect(() => {
    let cancelled = false;

    const detect = async (): Promise<Currency> => {
      if (Intl.DateTimeFormat().resolvedOptions().timeZone === "Asia/Dhaka") {
        return "BDT";
      }
      const response = await fetch("/api/geo");
      const { country } = (await response.json()) as { country?: string };
      return country === "BD" ? "BDT" : "USD";
    };

    detect()
      .then((resolved) => {
        if (!cancelled) setCurrency(resolved);
      })
      .catch(() => {});

    return () => {
      cancelled = true;
    };
  }, []);

  return currency;
}
