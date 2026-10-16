"use client";

import Link from "next/link";
import { useEffect } from "react";
import { RefreshCw, TriangleAlert } from "lucide-react";

export default function AdminError({
  error,
  reset,
}: {
  error: Error & { digest?: string };
  reset: () => void;
}) {
  useEffect(() => {
    console.error("[admin]", error);
  }, [error]);

  return (
    <div className="mx-auto max-w-lg py-16">
      <div className="mf-panel p-8 text-center">
        <span className="mx-auto mb-5 flex size-11 items-center justify-center rounded-xl border border-danger/25 bg-danger-dim text-danger">
          <TriangleAlert className="size-5" aria-hidden="true" />
        </span>
        <h1 className="font-display text-xl font-bold text-ink">
          Admin data could not load
        </h1>
        <p className="mt-2 text-[13px] leading-relaxed text-ink-tertiary">
          We couldn’t retrieve the admin data. Try again. {error.digest ? "If it continues, contact support with the reference below." : "Reload the page if it still cannot load."}
        </p>
        {error.digest ? (
          <p className="mt-3 font-mono text-[11px] text-ink-faint">
            ref {error.digest}
          </p>
        ) : null}

        <div className="mt-7 flex flex-col justify-center gap-2 sm:flex-row">
          <button
            type="button"
            onClick={reset}
            className="inline-flex h-10 items-center justify-center gap-2 rounded-xl bg-brand-400 px-5 text-[13px] font-bold text-brand-fg transition-colors hover:bg-brand-300"
          >
            <RefreshCw className="size-4" aria-hidden="true" />
            Try again
          </button>
          <Link
            href="/admin"
            className="inline-flex h-10 items-center justify-center rounded-xl border border-hairline bg-white/[0.04] px-5 text-[13px] font-semibold text-ink transition-colors hover:bg-white/[0.08]"
          >
            Back to admin
          </Link>
        </div>
          {error.digest ? <a href="/contact" className="mt-5 inline-block text-[13px] font-semibold text-ink-secondary underline underline-offset-4">Contact support</a> : null}
      </div>
    </div>
  );
}
