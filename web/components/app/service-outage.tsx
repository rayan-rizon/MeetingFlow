import { CloudOff, RefreshCw } from "lucide-react";

/**
 * Shown in place of the dashboard while Supabase cannot answer for a signed-in
 * visitor. It leads with reassurance (still signed in, nothing lost) before the
 * cause, because during an outage the first worry is "is my account gone?".
 * A plain anchor reloads the whole document: the next request may succeed.
 */
export function ServiceOutage() {
  return (
    <div className="flex min-h-screen items-center justify-center px-6 py-24">
      <div className="mf-panel w-full max-w-md p-8 text-center" role="alert">
        <span className="mx-auto mb-5 flex size-11 items-center justify-center rounded-xl border border-warn/25 bg-warn-dim text-warn">
          <CloudOff aria-hidden="true" className="size-5" />
        </span>
        <h1 className="font-display text-xl font-bold tracking-tight text-ink">
          We can’t reach your account right now
        </h1>
        <p className="mt-2 text-[13px] leading-relaxed text-ink-tertiary">
          You’re still signed in, and your plan, credits and meetings are safe. Our servers are having trouble, so this page can’t load yet.
        </p>
        <p className="mt-2 text-[13px] leading-relaxed text-ink-tertiary">
          The desktop app keeps your transcript while it reconnects.
        </p>
        <div className="mt-7 flex justify-center">
          <a
            href="/dashboard"
            className="inline-flex h-10 items-center justify-center gap-2 rounded-full bg-brand-400 px-5 text-[13px] font-bold text-brand-fg transition-[background-color,transform] duration-150 ease-out hover:bg-brand-300 active:scale-[0.97]"
          >
            <RefreshCw aria-hidden="true" className="size-4" />
            Try again
          </a>
        </div>
        <a href="/contact" className="mt-5 inline-block text-[13px] font-semibold text-ink-secondary underline underline-offset-4">
          Contact support
        </a>
      </div>
    </div>
  );
}
