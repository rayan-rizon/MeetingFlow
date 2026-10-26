"use client";

import Link from "next/link";
import { useEffect } from "react";
import { Home, RefreshCw, TriangleAlert } from "lucide-react";

export default function RootError({
  error,
  reset,
}: {
  error: Error & { digest?: string };
  reset: () => void;
}) {
  useEffect(() => {
    console.error("[app]", error);
  }, [error]);

  return (
    <div className="relative isolate flex min-h-screen items-center justify-center overflow-hidden px-6 py-24">
      <div
        aria-hidden="true"
        className="pointer-events-none absolute inset-0 -z-10"
      >
        <div className="absolute -top-40 left-1/2 h-[420px] w-[760px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(248_113_113/0.1),transparent_68%)]" />
        <div className="absolute inset-0 bg-lattice opacity-50" />
      </div>

      <div className="mf-panel w-full max-w-md p-8 text-center">
        <span className="mx-auto mb-5 flex size-11 items-center justify-center rounded-xl border border-danger/25 bg-danger-dim text-danger">
          <TriangleAlert className="size-5" />
        </span>

        <h1 className="font-display text-xl font-bold tracking-tight text-ink">
          Something went wrong
        </h1>
        <p className="mt-2 text-[13px] leading-relaxed text-ink-tertiary">
          This page could not be completed. Try again. {error.digest ? "If it continues, contact support with the reference below." : "Reload the page if it still cannot load."}
        </p>
        {/* The digest is what support needs to find this in the logs. */}
        {error.digest ? (
          <p className="mt-3 font-mono text-[11px] text-ink-faint">
            ref {error.digest}
          </p>
        ) : null}

        <div className="mt-7 flex flex-col justify-center gap-2 sm:flex-row">
          <button
            type="button"
            onClick={reset}
            className="inline-flex h-10 items-center justify-center gap-2 rounded-full bg-brand-400 px-5 text-[13px] font-bold text-brand-fg transition-colors hover:bg-brand-300"
          >
            <RefreshCw className="size-4" />
            Try again
          </button>
          <Link
            href="/"
            className="inline-flex h-10 items-center justify-center gap-2 rounded-full border border-hairline bg-white/[0.04] px-5 text-[13px] font-semibold text-ink transition-colors hover:bg-white/[0.08]"
          >
            <Home className="size-4" />
            Go home
          </Link>
        </div>
          {error.digest ? <a href="/contact" className="mt-5 inline-block text-[13px] font-semibold text-ink-secondary underline underline-offset-4">Contact support</a> : null}
      </div>
    </div>
  );
}
