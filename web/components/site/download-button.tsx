"use client";

import { useState } from "react";
import { ArrowRight, CheckCircle2 } from "lucide-react";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import { downloadButtonClassName } from "@/components/site/download-button-styles";
import type { PlatformId } from "@/lib/downloads";

/**
 * The primary download button on /download.
 *
 * A plain link would start the download and leave the page unchanged, which
 * is the moment people most often wonder whether anything happened. After the
 * click this swaps the caption under the button for a confirmation, a link to
 * the install steps, and a retry link in case the browser blocked the file.
 */
export function DownloadButton({
  href,
  platform,
  name,
  beta = false,
}: {
  href: string;
  platform: PlatformId;
  name: string;
  beta?: boolean;
}) {
  const [started, setStarted] = useState(false);
  const Icon = platform === "windows" ? WindowsIcon : AppleIcon;

  return (
    <div className="flex flex-col items-center">
      <span className="inline-flex w-full sm:w-auto">
        <a
          href={href}
          onClick={() => setStarted(true)}
          className={`${downloadButtonClassName} h-12 w-full gap-2.5 px-7 text-[14.5px] sm:w-auto`}
        >
          <span
            aria-hidden="true"
            className="pointer-events-none absolute inset-0 -translate-x-full rounded-full bg-gradient-to-r from-transparent via-white/25 to-transparent transition-transform duration-500 group-hover:translate-x-full"
          />
          <Icon size={17} className="relative z-10 -mt-0.5 shrink-0" />
          <span className="relative z-10">Download{beta ? " beta" : ""} for {name} — free</span>
        </a>
      </span>

      <div aria-live="polite" className="mt-4 min-h-6 text-[13px]">
        {started ? (
          <p className="animate-rise flex flex-wrap items-center justify-center gap-x-2 gap-y-1 text-ink-secondary">
            <CheckCircle2 className="size-4 text-ok" />
            <span>Your download has started.</span>
            <a
              href="#install"
              className="inline-flex items-center gap-1 font-semibold text-brand-300 hover:text-brand-200"
            >
              Next steps <ArrowRight className="size-3" />
            </a>
            <span className="text-ink-faint">·</span>
            <a href={href} className="text-ink-tertiary underline-offset-4 hover:text-ink hover:underline">
              Try again
            </a>
          </p>
        ) : null}
      </div>
    </div>
  );
}
