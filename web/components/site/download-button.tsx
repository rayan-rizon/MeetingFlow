"use client";

import { useState } from "react";
import { ArrowRight, CheckCircle2, Download } from "lucide-react";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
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
}: {
  href: string;
  platform: PlatformId;
  name: string;
}) {
  const [started, setStarted] = useState(false);
  const Icon = platform === "windows" ? WindowsIcon : AppleIcon;

  return (
    <div className="flex flex-col items-center">
      <span data-magnetic className="inline-flex">
        <a
          href={href}
          onClick={() => setStarted(true)}
          className="group relative inline-flex h-14 items-center justify-center gap-3 overflow-hidden rounded-full bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] px-9 text-[16px] font-bold text-brand-fg shadow-btn-3d transition-all duration-200 hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-active"
        >
          <span
            aria-hidden="true"
            className="pointer-events-none absolute inset-0 -translate-x-full rounded-full bg-gradient-to-r from-transparent via-white/35 to-transparent transition-transform duration-700 group-hover:translate-x-full"
          />
          <Icon size={19} className="relative -mt-0.5" />
          <span className="relative">Download for {name}</span>
          <Download className="relative size-4 transition-transform duration-200 group-hover:translate-y-0.5" />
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
