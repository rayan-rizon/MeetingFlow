import Link from "next/link";
import { ArrowRight, Clock3, Download } from "lucide-react";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import type { DownloadCta } from "@/lib/downloads";
import { cn } from "@/lib/utils";

/**
 * The one place the app asks someone to install the desktop build.
 *
 * It renders for the visitor's own platform rather than showing every mark at
 * once: a Mac visitor sees an Apple button that downloads, a Windows visitor
 * sees a Windows button that is honest about not being ready, and an
 * unrecognised visitor is sent to the download page to pick. Showing a Windows
 * icon to a Mac user was asking them to do the matching themselves, and
 * offering a Windows build we have not shipped was worse than that.
 */

function PlatformMark({
  platform,
  className,
}: {
  platform: DownloadCta["platform"];
  className?: string;
}) {
  if (platform === "mac") return <AppleIcon className={className} size={15} />;
  if (platform === "windows") return <WindowsIcon className={className} size={15} />;
  return <Download className={cn("size-[15px]", className)} />;
}

/** Compact variant for the header bar. */
export function GetAppButton({
  cta,
  className,
}: {
  cta: DownloadCta;
  className?: string;
}) {
  if (!cta.available) {
    return (
      <span
        title={cta.detail}
        className={cn(
          "hidden h-8 items-center gap-2 rounded-lg border border-hairline bg-white/[0.03] px-3 text-[12.5px] font-medium text-ink-tertiary sm:inline-flex",
          className,
        )}
      >
        <PlatformMark platform={cta.platform} className="shrink-0 opacity-70" />
        {cta.label}
      </span>
    );
  }

  return (
    <Link
      href={cta.href}
      {...(cta.href.startsWith("http")
        ? { target: "_blank", rel: "noreferrer" }
        : {})}
      className={cn(
        // Brand fill rather than the previous ghost border: this is the one
        // action on the page that moves someone from "signed up" to "using
        // it", and it was styled like a tertiary link.
        "group hidden h-8 items-center gap-2 rounded-lg bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] px-3 text-[12.5px] font-bold text-brand-fg shadow-btn-3d transition-all duration-200 hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-active sm:inline-flex",
        className,
      )}
    >
      <span className="relative -top-0.5 flex size-4 shrink-0 items-center justify-center">
        <PlatformMark platform={cta.platform} className="shrink-0" />
      </span>
      <span className="leading-none">{cta.label}</span>
      <span className="flex size-4 shrink-0 items-center justify-center">
        <ArrowRight className="size-3.5 transition-transform duration-200 group-hover:translate-x-0.5" />
      </span>
    </Link>
  );
}

/** Full-width variant for the getting-started checklist. */
export function GetAppStep({ cta }: { cta: DownloadCta }) {
  if (!cta.available) {
    return (
      <div className="flex h-full items-start gap-3 px-5 py-4">
        <span className="mt-0.5 flex size-8 shrink-0 items-center justify-center rounded-lg border border-hairline-subtle bg-white/[0.03] text-ink-faint">
          <Clock3 className="size-4" />
        </span>
        <span className="min-w-0 flex-1">
          <span className="flex items-center gap-2 text-[13px] font-semibold text-ink">
            {cta.label}
          </span>
          <span className="mt-0.5 block text-xs leading-relaxed text-ink-tertiary">
            {cta.detail}
          </span>
        </span>
      </div>
    );
  }

  return (
    <Link
      href={cta.href}
      {...(cta.href.startsWith("http")
        ? { target: "_blank", rel: "noreferrer" }
        : {})}
      className="group flex h-full items-start gap-3 px-5 py-4 transition-colors hover:bg-white/[0.03]"
    >
      <span className="mt-0.5 flex size-8 shrink-0 items-center justify-center rounded-lg border border-brand-400/30 bg-brand-400/10 text-brand-300 transition-colors group-hover:border-brand-400/50 group-hover:bg-brand-400/15">
        <PlatformMark platform={cta.platform} />
      </span>
      <span className="min-w-0 flex-1">
        <span className="flex items-center gap-1.5 text-[13px] font-semibold text-ink">
          {cta.label}
          <ArrowRight className="size-3.5 shrink-0 text-brand-300 transition-transform duration-200 group-hover:translate-x-0.5" />
        </span>
        <span className="mt-0.5 block text-xs leading-relaxed text-ink-tertiary">
          {cta.detail}
        </span>
      </span>
    </Link>
  );
}
