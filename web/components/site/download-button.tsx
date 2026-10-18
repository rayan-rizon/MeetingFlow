"use client";

import { useEffect, useRef } from "react";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import { downloadButtonClassName } from "@/components/site/download-button-styles";
import type { PlatformId } from "@/lib/downloads";

/**
 * The primary download button on /download.
 *
 * The page-level hero owns the confirmation state. This component stays focused
 * on handing off to the installer, with an optional automatic start for routed
 * download links.
 */
export function DownloadButton({
  href,
  platform,
  name,
  autoStart = false,
  size = "default",
}: {
  href: string;
  platform: PlatformId;
  name: string;
  autoStart?: boolean;
  size?: "default" | "hero";
}) {
  const linkRef = useRef<HTMLAnchorElement>(null);
  const Icon = platform === "windows" ? WindowsIcon : AppleIcon;
  const isHero = size === "hero";

  useEffect(() => {
    if (!autoStart) return;
    const timer = window.setTimeout(() => {
      linkRef.current?.click();
    }, 180);
    return () => window.clearTimeout(timer);
  }, [autoStart]);

  return (
    <div className="flex flex-col items-center">
      <span className="inline-flex w-full sm:w-auto">
        <a
          ref={linkRef}
          href={href}
          className={`${downloadButtonClassName} ${
            isHero
              ? "h-13.5 w-full gap-3 px-8 text-[15.5px] sm:w-auto"
              : "h-12 w-full gap-2.5 px-7 text-[14.5px] sm:w-auto"
          }`}
        >
          <span
            aria-hidden="true"
            className="pointer-events-none absolute inset-0 -translate-x-full rounded-full bg-gradient-to-r from-transparent via-white/25 to-transparent transition-transform duration-500 group-hover:translate-x-full"
          />
          <Icon size={isHero ? 19 : 17} className="relative z-10 -mt-0.5 shrink-0" />
          <span className="relative z-10 font-bold">Download for {name}</span>
        </a>
      </span>
    </div>
  );
}
