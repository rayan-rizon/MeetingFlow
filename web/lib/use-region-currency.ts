"use client";

import { useEffect, useState } from "react";
import type { Currency } from "@/lib/plans";

export type { Currency };

/**
 * Currency is location-based, not a visitor choice: Bangladesh sees taka at a
 * lower local price, everyone else sees USD. Used by every price on the public
 * site (landing teaser, /pricing) so a visitor never sees one currency on one
 * page and a different one on the next.
 *
 * The answer comes from `/api/geo`, which reads the platform's geo-IP header on
 * the server. It used to be decided here instead, from
 * `Intl.DateTimeFormat().resolvedOptions().timeZone` — which is a machine
 * setting, so anyone could show themselves the taka price by moving their clock
 * to Dhaka. Nothing about the currency is decided on the client any more.
 *
 * What this returns is display only. It is never sent to checkout: the server
 * re-derives the currency from the request it actually receives, so tampering
 * with this value changes what the page says and not what anyone is charged.
 */
export function useRegionCurrency(): Currency {
  const [currency, setCurrency] = useState<Currency>("USD");

  useEffect(() => {
    const controller = new AbortController();

    fetch("/api/geo", { signal: controller.signal })
      .then((response) => response.json() as Promise<{ currency?: string }>)
      .then((payload) => {
        if (payload.currency === "BDT") setCurrency("BDT");
      })
      .catch(() => {
        // Offline or blocked: USD is the correct thing to keep showing.
      });

    return () => controller.abort();
  }, []);

  return currency;
}
