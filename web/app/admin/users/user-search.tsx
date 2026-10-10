"use client";

import { useRouter, useSearchParams } from "next/navigation";
import { useEffect, useState, useTransition } from "react";
import { Loader2, Search, X } from "lucide-react";
import { FIELD } from "@/components/console/kit";
import { cn } from "@/lib/utils";

/**
 * Search + plan filter. Both live in the URL so a filtered view can be shared
 * and the browser back button behaves. Typing is debounced so each keystroke
 * does not fire a server round trip.
 */
export function UserSearch({
  plans,
}: {
  plans: { id: string; name: string }[];
}) {
  const router = useRouter();
  const params = useSearchParams();
  const [pending, startTransition] = useTransition();

  const [query, setQuery] = useState(params.get("q") ?? "");
  const plan = params.get("plan") ?? "";

  function push(next: { q?: string; plan?: string }) {
    const search = new URLSearchParams(params.toString());

    if (next.q !== undefined) {
      if (next.q) search.set("q", next.q);
      else search.delete("q");
    }
    if (next.plan !== undefined) {
      if (next.plan) search.set("plan", next.plan);
      else search.delete("plan");
    }
    // Any filter change invalidates the current page offset.
    search.delete("page");

    startTransition(() => {
      router.replace(`/admin/users?${search.toString()}`);
    });
  }

  useEffect(() => {
    const current = params.get("q") ?? "";
    if (query === current) return;

    const timer = setTimeout(() => push({ q: query }), 300);
    return () => clearTimeout(timer);
    // `push` and `params` are intentionally excluded: this effect only reacts
    // to the user typing, not to the URL updating underneath it.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [query]);

  return (
    <div className="flex flex-col gap-3 sm:flex-row">
      <div className="relative flex-1">
        <Search
          aria-hidden="true"
          className="pointer-events-none absolute start-3 top-1/2 size-3.5 -translate-y-1/2 text-ink-faint"
        />
        <input
          type="search"
          value={query}
          onChange={(event) => setQuery(event.target.value)}
          placeholder="Search by email or name"
          aria-label="Search users"
          className={cn(FIELD, "ps-9 pe-9")}
        />
        <span className="absolute end-3 top-1/2 -translate-y-1/2 flex items-center">
          {pending ? (
            <Loader2 aria-hidden="true" className="size-3.5 animate-spin text-ink-faint" />
          ) : query ? (
            <button
              type="button"
              onClick={() => setQuery("")}
              aria-label="Clear search"
              className="flex size-6 items-center justify-center -mr-1 rounded-md text-ink-faint transition-[color,background-color,border-color,scale] duration-150 ease-out hover:bg-white/[0.06] hover:text-ink-secondary active:scale-[0.96]"
            >
              <X className="size-3.5" aria-hidden="true" />
            </button>
          ) : null}
        </span>
      </div>

      <select
        value={plan}
        onChange={(event) => push({ plan: event.target.value })}
        aria-label="Filter by plan"
        className={cn(FIELD, "sm:w-48")}
      >
        <option value="" className="bg-surface-overlay">
          All plans
        </option>
        {plans.map((item) => (
          <option key={item.id} value={item.id} className="bg-surface-overlay">
            {item.name}
          </option>
        ))}
      </select>
    </div>
  );
}
