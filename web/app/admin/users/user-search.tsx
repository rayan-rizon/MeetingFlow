"use client";

import { useRouter, useSearchParams } from "next/navigation";
import { useEffect, useState, useTransition } from "react";
import { Loader2, Search, X } from "lucide-react";
import { fieldClass } from "@/components/ui/primitives";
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
        <Search className="pointer-events-none absolute left-4 top-1/2 size-4 -translate-y-1/2 text-ink-faint" />
        <input
          type="search"
          value={query}
          onChange={(event) => setQuery(event.target.value)}
          placeholder="Search by email or name"
          aria-label="Search users"
          className={cn(fieldClass, "pl-11 pr-11")}
        />
        <span className="absolute right-4 top-1/2 -translate-y-1/2">
          {pending ? (
            <Loader2 className="size-4 animate-spin text-ink-faint" />
          ) : query ? (
            <button
              type="button"
              onClick={() => setQuery("")}
              aria-label="Clear search"
              className="text-ink-faint transition-colors hover:text-ink-secondary"
            >
              <X className="size-4" />
            </button>
          ) : null}
        </span>
      </div>

      <select
        value={plan}
        onChange={(event) => push({ plan: event.target.value })}
        aria-label="Filter by plan"
        className={cn(fieldClass, "sm:w-52")}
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
