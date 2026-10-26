"use client";

import { useEffect } from "react";
import "@/app/globals.css";
import { fontClassNames } from "@/lib/fonts";

/**
 * Replaces the root layout entirely when the layout itself throws, so it has to
 * render its own <html>/<body> — and therefore re-import the stylesheet and
 * font variables that layout.tsx normally provides.
 */
export default function GlobalError({
  error,
  reset,
}: {
  error: Error & { digest?: string };
  reset: () => void;
}) {
  useEffect(() => {
    console.error("[global]", error);
  }, [error]);

  return (
    <html lang="en" className={fontClassNames}>
      <body className="flex min-h-screen items-center justify-center bg-surface-base px-6 font-sans text-ink antialiased">
        <div className="mf-panel w-full max-w-md p-8 text-center">
          <span className="mx-auto mb-5 flex size-11 items-center justify-center rounded-xl border border-danger/25 bg-danger-dim text-danger">
            {/* Inline SVG rather than lucide: this route must render even if a
                chunk failed to load, so it takes no extra dependency. */}
            <svg
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              strokeWidth="2"
              strokeLinecap="round"
              strokeLinejoin="round"
              className="size-5"
              aria-hidden="true"
            >
              <path d="m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3Z" />
              <path d="M12 9v4" />
              <path d="M12 17h.01" />
            </svg>
          </span>

          <h1 className="font-display text-xl font-bold tracking-tight text-ink">
            The app failed to load
          </h1>
          <p className="mt-2 text-[13px] leading-relaxed text-ink-tertiary">
            Meeting Flow couldn’t load this page. Try reloading it. {error.digest ? "If it still fails, contact support with the reference below." : ""}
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
              className="inline-flex h-10 items-center justify-center rounded-full bg-brand-400 px-5 text-[13px] font-bold text-brand-fg transition-colors hover:bg-brand-300"
            >
              Reload
            </button>
            {/* Intentionally a plain anchor, not next/link: the React tree is
                already broken here, so a full document load is the only way
                out. Client-side navigation would re-enter the crashed tree. */}
            {/* eslint-disable-next-line @next/next/no-html-link-for-pages */}
            <a
              href="/"
              className="inline-flex h-10 items-center justify-center rounded-full border border-hairline bg-white/[0.04] px-5 text-[13px] font-semibold text-ink transition-colors hover:bg-white/[0.08]"
            >
              Go home
            </a>
          </div>
          {error.digest ? <a href="/contact" className="mt-5 inline-block text-[13px] font-semibold text-ink-secondary underline underline-offset-4">Contact support</a> : null}
        </div>
      </body>
    </html>
  );
}
