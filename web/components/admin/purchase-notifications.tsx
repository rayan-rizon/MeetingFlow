"use client";

import { useEffect, useState } from "react";
import { createClient } from "@/lib/supabase/client";

const READ_EVENT = "mf:admin-purchases-read";
const EPOCH = "1970-01-01T00:00:00.000Z";
const POLL_MS = 30_000;
const DEDUP_MS = 5_000;
const readKey = (userId: string) => `mf.admin.purchases-read.${userId}`;

function readThrough(userId: string): string {
  try {
    const value = window.localStorage.getItem(readKey(userId));
    return value && Number.isFinite(Date.parse(value)) ? value : EPOCH;
  } catch {
    return EPOCH;
  }
}

/** Count confirmed payments only; the table's staff RLS also protects this query. */
export function useUnreadPurchases(userId: string): number {
  const [count, setCount] = useState(0);

  useEffect(() => {
    const supabase = createClient();
    let disposed = false;
    let inFlight = false;
    let queued = false;
    let lastSuccess = 0;
    let controller: AbortController | null = null;
    let seen = readThrough(userId);

    async function refresh(force = false) {
      if (disposed || document.visibilityState === "hidden") return;
      if (inFlight) {
        // Only a changed read cursor requires another query after this one.
        queued ||= force;
        return;
      }
      if (!force && Date.now() - lastSuccess < DEDUP_MS) return;
      inFlight = true;
      const cursor = seen;
      controller = new AbortController();
      try {
        const result = await supabase
          .from("confirmed_purchases")
          .select("recorded_at")
          .gt("recorded_at", cursor)
          .order("recorded_at", { ascending: false })
          .limit(100)
          .abortSignal(controller.signal);
        if (!disposed && cursor === seen && !result.error && result.data !== null) {
          // The badge displays 99+, so scanning/counting beyond 100 is wasted work.
          setCount(result.data.length);
          lastSuccess = Date.now();
        }
      } catch {
        // Keep the last known count and retry on the next poll or focus.
      } finally {
        inFlight = false;
        if (queued) {
          queued = false;
          void refresh(true);
        }
      }
    }

    function onWake() {
      void refresh();
    }

    function onRead(event: Event) {
      const detail = (event as CustomEvent<{ userId: string; through: string }>).detail;
      if (detail.userId !== userId || detail.through <= seen) return;
      seen = detail.through;
      void refresh(true);
    }

    function onStorage(event: StorageEvent) {
      if (event.key !== readKey(userId) && event.key !== null) return;
      const next = readThrough(userId);
      if (next === seen) return;
      seen = next;
      void refresh(true);
    }

    void refresh();
    const timer = window.setInterval(onWake, POLL_MS);
    window.addEventListener(READ_EVENT, onRead);
    window.addEventListener("storage", onStorage);
    window.addEventListener("focus", onWake);
    document.addEventListener("visibilitychange", onWake);
    return () => {
      disposed = true;
      controller?.abort();
      window.clearInterval(timer);
      window.removeEventListener(READ_EVENT, onRead);
      window.removeEventListener("storage", onStorage);
      window.removeEventListener("focus", onWake);
      document.removeEventListener("visibilitychange", onWake);
    };
  }, [userId]);

  return count;
}

/** Acknowledge only the snapshot actually rendered, never payments arriving later. */
export function PurchasesRead({ userId, through }: { userId: string; through: string | null }) {
  useEffect(() => {
    if (!through) return;
    const previous = readThrough(userId);
    const next = previous > through ? previous : through;
    try {
      window.localStorage.setItem(readKey(userId), next);
    } catch {
      // Still clear the badge in this tab when browser storage is unavailable.
    }
    window.dispatchEvent(new CustomEvent(READ_EVENT, { detail: { userId, through: next } }));
  }, [userId, through]);
  return null;
}
