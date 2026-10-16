import { DECK } from "@/components/console/kit";
import { cn } from "@/lib/utils";

/**
 * Shown inside the admin shell the moment a sidebar link is clicked. Every
 * admin page renders dynamically from several RPCs; without this boundary the
 * previous page sat frozen until the next one had finished on the server, which
 * read as a dead click. It is also what Next prefetches for the sidebar links,
 * so the swap is immediate.
 */
const BAR = "rounded bg-white/[0.05] animate-pulse motion-reduce:animate-none";

export default function AdminLoading() {
  return (
    <div className="space-y-4" aria-busy="true" aria-label="Loading">
      <div className="space-y-2">
        <div className={cn(BAR, "h-6 w-40")} />
        <div className={cn(BAR, "h-3 w-80 max-w-full")} />
      </div>
      <div className={cn(DECK, "grid grid-cols-2 gap-px overflow-hidden sm:grid-cols-4")}>
        {Array.from({ length: 4 }, (_, i) => (
          <div key={i} className="space-y-2 px-3.5 py-3">
            <div className={cn(BAR, "h-2.5 w-16")} />
            <div className={cn(BAR, "h-5 w-24")} />
          </div>
        ))}
      </div>
      <div className="grid grid-cols-12 gap-4">
        <div className={cn(DECK, "col-span-12 h-64 lg:col-span-4")} />
        <div className={cn(DECK, "col-span-12 h-64 lg:col-span-8")} />
      </div>
    </div>
  );
}
