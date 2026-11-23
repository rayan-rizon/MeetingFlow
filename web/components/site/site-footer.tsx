import Link from "next/link";
import Image from "next/image";
import { ArrowRight, Download } from "lucide-react";
import { BrandLogo } from "@/components/brand-logo";
import { SparkleIcon } from "@/components/ui/sparkle-icon";
import { getReleases } from "@/lib/downloads";
import { RELEASES } from "@/lib/changelog";
import { cn } from "@/lib/utils";

type BadgeTone = "brand" | "neutral" | "soon";

type FooterLink = {
  label: string;
  href: string;
  badge?: string;
  badgeTone?: BadgeTone;
  external?: boolean;
};

const navigation: { title: string; links: FooterLink[] }[] = [
  {
    title: "Product",
    links: [
      { label: "How it works", href: "/#how-it-works" },
      { label: "Features", href: "/#features" },
      { label: "AI interview assistant", href: "/ai-interview-assistant" },
      { label: "Interview copilot", href: "/interview-copilot" },
      { label: "Client calls", href: "/freelance-client-calls" },
      { label: "Compare alternatives", href: "/compare" },
      { label: "Pricing", href: "/pricing" },
      // Derived from the release notes so the footer never advertises a stale version.
      { label: "Changelog", href: "/changelog", badge: `v${RELEASES[0].version}`, badgeTone: "brand" },
    ],
  },
  {
    title: "Download",
    links: [
      { label: "All platforms", href: "/download" },
      // The Mac build is arm64-only (the Rust core ships no x86 slice), so it is not "Universal".
      { label: "macOS", href: "/download#mac", badge: "Apple silicon", badgeTone: "neutral" },
      { label: "Windows", href: "/download#windows", badge: getReleases().some((release) => release.id === "windows" && release.status === "live") ? "x64" : "Soon", badgeTone: "neutral" },
      { label: "System requirements", href: "/download#requirements" },
    ],
  },
  {
    title: "Account",
    links: [
      { label: "Sign in", href: "/sign-in" },
      { label: "Dashboard", href: "/dashboard" },
      { label: "Usage & Billing", href: "/dashboard/billing" },
      { label: "Reset password", href: "/reset-password" },
    ],
  },
  {
    title: "Company",
    links: [
      { label: "Help center", href: "/help" },
      { label: "Contact support", href: "/contact" },
      { label: "Security & Stealth", href: "/security" },
      { label: "Privacy policy", href: "/privacy" },
      { label: "Terms of service", href: "/terms" },
      { label: "Refund policy", href: "/refunds" },
    ],
  },
];

function SocialIconLink({
  href,
  label,
  children,
}: {
  href: string;
  label: string;
  children: React.ReactNode;
}) {
  return (
    <a
      href={href}
      target="_blank"
      rel="noreferrer"
      aria-label={label}
      className="flex size-10 items-center justify-center rounded-xl sm:size-8 sm:rounded-lg border border-white/[0.05] bg-white/[0.03] text-ink-secondary transition-all duration-200 hover:border-white/[0.06] hover:bg-white/[0.08] hover:text-white active:scale-95 [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:text-[#52525B] [html[data-theme=light]_&]:shadow-xs [html[data-theme=light]_&]:hover:border-black/[0.15] [html[data-theme=light]_&]:hover:bg-[#FFF7ED] [html[data-theme=light]_&]:hover:text-[#171717]"
    >
      {children}
    </a>
  );
}

function FooterSocialLinks() {
  return (
    <div className="flex items-center gap-2 sm:gap-1.5">
      <SocialIconLink href="https://x.com" label="X (formerly Twitter)">
        <svg
          viewBox="0 0 24 24"
          width="12"
          height="12"
          fill="currentColor"
          aria-hidden="true"
        >
          <path d="M18.244 2.25h3.308l-7.227 8.26 8.502 11.24H16.17l-5.214-6.817L4.99 21.75H1.68l7.73-8.835L1.254 2.25H8.08l4.713 6.231zm-1.161 17.52h1.833L7.084 4.126H5.117z" />
        </svg>
      </SocialIconLink>

      <SocialIconLink href="https://www.facebook.com" label="Facebook">
        <svg
          viewBox="0 0 24 24"
          width="13"
          height="13"
          fill="currentColor"
          aria-hidden="true"
        >
          <path d="M13.5 21v-8h2.75l.5-3h-3.25V8.05c0-.87.28-1.55 1.6-1.55h1.7V3.82c-.3-.04-1.32-.12-2.5-.12-2.47 0-4.16 1.5-4.16 4.25V10H7.35v3h2.79v8h3.36Z" />
        </svg>
      </SocialIconLink>

      <SocialIconLink href="https://www.instagram.com" label="Instagram">
        <svg
          viewBox="0 0 24 24"
          width="14"
          height="14"
          fill="none"
          stroke="currentColor"
          strokeWidth="1.8"
          strokeLinecap="round"
          strokeLinejoin="round"
          aria-hidden="true"
        >
          <rect width="18" height="18" x="3" y="3" rx="5" />
          <circle cx="12" cy="12" r="4" />
          <path d="M17.5 6.5h.01" />
        </svg>
      </SocialIconLink>

      <SocialIconLink href="/contact" label="Contact">
        <svg
          viewBox="0 0 24 24"
          width="13"
          height="13"
          fill="none"
          stroke="currentColor"
          strokeWidth="2"
          strokeLinecap="round"
          strokeLinejoin="round"
          aria-hidden="true"
        >
          <rect width="20" height="16" x="2" y="4" rx="2" />
          <path d="m22 7-8.97 5.7a1.94 1.94 0 0 1-2.06 0L2 7" />
        </svg>
      </SocialIconLink>
    </div>
  );
}

const BADGE_TONE: Record<BadgeTone, string> = {
  brand:
    "border-white/[0.12] bg-gradient-to-b from-white/[0.08] to-white/[0.02] text-brand-300 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.14)] backdrop-blur-md [html[data-theme=light]_&]:border-brand-500/20 [html[data-theme=light]_&]:bg-brand-50/80 [html[data-theme=light]_&]:text-brand-600 [html[data-theme=light]_&]:shadow-xs",
  neutral:
    "border-white/[0.08] bg-white/[0.03] text-ink-secondary shadow-[inset_0_1px_0_0_rgba(255,255,255,0.06)] backdrop-blur-md [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-black/[0.03] [html[data-theme=light]_&]:text-[#52525B] [html[data-theme=light]_&]:shadow-none",
  soon:
    "border-white/[0.07] bg-white/[0.02] text-ink-tertiary backdrop-blur-md [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-black/[0.02] [html[data-theme=light]_&]:text-[#71717A]",
};

/** One badge shape for the whole footer: a small pill that reads at a glance. */
function FooterBadge({
  children,
  tone = "neutral",
  className,
}: {
  children: React.ReactNode;
  tone?: BadgeTone;
  className?: string;
}) {
  return (
    <span
      className={cn(
        "inline-flex h-[18px] shrink-0 items-center gap-1 rounded-full border px-2 font-sans text-[10.5px] leading-none font-medium tracking-tight whitespace-nowrap",
        BADGE_TONE[tone],
        className,
      )}
    >
      {tone === "soon" ? (
        <span aria-hidden="true" className="size-1 rounded-full bg-amber-400/80" />
      ) : null}
      {children}
    </span>
  );
}

function FooterBrandCol({ downloadHref }: { downloadHref: string }) {
  return (
    <div className="flex flex-col items-center text-center sm:items-start sm:text-left">
      <div className="flex items-center gap-3">
        <BrandLogo
          href="/"
          className="group flex items-center gap-2.5"
          iconClassName="size-9 shrink-0 transition-transform duration-300 group-hover:scale-105 sm:size-8"
          textClassName="font-display text-[21px] font-bold tracking-[-0.02em] text-ink group-hover:text-white [html[data-theme=light]_&]:group-hover:text-[#171717] transition-colors sm:text-[18px]"
        />
        <FooterBadge tone="brand" className="mf-sheen h-5 gap-1.5 px-2.5 text-[11px]">
          <SparkleIcon className="size-3.5" />
          Copilot
        </FooterBadge>
      </div>

      <p className="mt-3 max-w-[34ch] text-[14px] text-balance sm:text-pretty leading-relaxed text-ink-secondary sm:text-[13px] [html[data-theme=light]_&]:text-[#52525B]">
        Private, real-time answers for interviews and client calls, hidden
        from screen share.
      </p>

      {/* Quick CTA button & Social row */}
      <div className="mt-5 flex w-full flex-col items-center gap-3.5 sm:mt-4 sm:w-auto sm:flex-row sm:flex-wrap sm:items-center sm:gap-3">
        <Link
          href={downloadHref}
          className="group relative inline-flex h-11 w-full items-center justify-center sm:w-auto gap-2 overflow-hidden rounded-full bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] px-5 text-[14px] font-bold sm:h-8 sm:gap-1.5 sm:px-3.5 sm:text-[12px] text-brand-fg shadow-btn-3d transition-all duration-200 hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-active"
        >
          <span
            aria-hidden="true"
            className="pointer-events-none absolute inset-0 -translate-x-full rounded-full bg-gradient-to-r from-transparent via-white/30 to-transparent transition-transform duration-500 group-hover:translate-x-full"
          />
          <Download size={13} />
          <span>Get Meeting Flow</span>
          <ArrowRight className="size-2.5 transition-transform duration-200 group-hover:translate-x-0.5" />
        </Link>

        <FooterSocialLinks />
      </div>

      <a
        href="https://formac.app"
        target="_blank"
        rel="noopener"
        className="mt-4 inline-flex transition-opacity hover:opacity-85"
      >
        <Image
          src="https://formac.app/badge.svg"
          alt="Featured on Formac"
          width="200"
          height="54"
          unoptimized
        />
      </a>
    </div>
  );
}

function FooterNavGrid() {
  return (
    <div className="grid grid-cols-2 gap-x-4 gap-y-7 border-t border-white/[0.05] pt-7 sm:grid-cols-4 sm:gap-y-6 lg:gap-7 lg:border-t-0 lg:pt-0 [html[data-theme=light]_&]:border-black/[0.06]">
      {navigation.map((group) => (
        <nav key={group.title} aria-label={group.title} className="flex flex-col items-center text-center sm:items-start sm:text-left">
          <h3 className="font-mono text-[12.5px] font-semibold uppercase tracking-[0.14em] text-white/90 sm:text-[11.5px] [html[data-theme=light]_&]:text-[#171717]">
            {group.title}
          </h3>
          <ul className="mt-2.5 space-y-0 sm:mt-3 sm:space-y-2">
            {group.links.map((link) => (
              <li key={`${group.title}-${link.label}`}>
                {link.external ? (
                  <a
                    href={link.href}
                    target="_blank"
                    rel="noreferrer"
                    className="group inline-flex min-h-8 items-center gap-2 text-[13.5px] text-ink-secondary transition-colors duration-150 hover:text-white sm:min-h-0 sm:text-[12.5px] [html[data-theme=light]_&]:text-[#52525B] [html[data-theme=light]_&]:hover:text-[#171717]"
                  >
                    <span className="whitespace-nowrap">{link.label}</span>
                    {link.badge ? (
                      <FooterBadge tone={link.badgeTone}>{link.badge}</FooterBadge>
                    ) : null}
                  </a>
                ) : (
                  <Link
                    href={link.href}
                    className="group inline-flex min-h-8 items-center gap-2 text-[13.5px] text-ink-secondary transition-colors duration-150 hover:text-white sm:min-h-0 sm:text-[12.5px] [html[data-theme=light]_&]:text-[#52525B] [html[data-theme=light]_&]:hover:text-[#171717]"
                  >
                    <span className="whitespace-nowrap">{link.label}</span>
                    {link.badge ? (
                      <FooterBadge tone={link.badgeTone}>{link.badge}</FooterBadge>
                    ) : null}
                  </Link>
                )}
              </li>
            ))}
          </ul>
        </nav>
      ))}
    </div>
  );
}

/**
 * Large wordmark closing the page. Bright enough to read as type rather than
 * a smudge, still well below the links above it; static, because a breathing
 * opacity loop dimmed it further and never ends.
 */
function FooterWatermark() {
  return (
    <div
      aria-hidden="true"
      className="pointer-events-none mt-6 mb-0 flex select-none sm:mt-2 items-center justify-center overflow-hidden"
    >
      <span
        className="relative font-display text-[clamp(2.2rem,11.2vw,9.5rem)] font-black tracking-[-0.04em] bg-gradient-to-b from-white/[0.17] via-white/[0.08] to-white/[0.015] [html[data-theme=light]_&]:from-black/[0.08] [html[data-theme=light]_&]:via-black/[0.035] [html[data-theme=light]_&]:to-transparent bg-clip-text text-transparent leading-none whitespace-nowrap"
      >
        MEETING FLOW
      </span>
    </div>
  );
}

function FooterBottomBar({ year }: { year: number }) {
  return (
    <div className="flex flex-col-reverse items-center gap-2 border-t border-white/[0.05] pt-3.5 sm:flex-row sm:justify-between sm:pt-3 [html[data-theme=light]_&]:border-black/[0.06]">
      <p className="text-[12px] text-ink-secondary [html[data-theme=light]_&]:text-[#71717A]">
        © {year} Meeting Flow, Inc. All rights reserved.
      </p>
      <nav aria-label="Legal" className="flex items-center gap-5 text-[12.5px] text-ink-secondary sm:gap-4 sm:text-[11.5px] sm:text-ink-secondary [html[data-theme=light]_&]:text-[#52525B]">
        <Link href="/privacy" className="transition-colors hover:text-white [html[data-theme=light]_&]:hover:text-[#171717]">Privacy</Link>
        <Link href="/terms" className="transition-colors hover:text-white [html[data-theme=light]_&]:hover:text-[#171717]">Terms</Link>
        <Link href="/security" className="transition-colors hover:text-white [html[data-theme=light]_&]:hover:text-[#171717]">Security</Link>
      </nav>
    </div>
  );
}

export function SiteFooter() {
  const downloadHref = "/download";
  const year = new Date().getFullYear();

  return (
    <footer className="relative isolate overflow-hidden border-t border-white/[0.035] bg-[#000000] [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-[#FFF7ED] text-ink">
      {/* ── Ambient lighting top seam ────────────────────────────────────── */}
      <div
        aria-hidden="true"
        className="pointer-events-none absolute inset-x-0 top-0 h-px bg-gradient-to-r from-transparent via-brand-400/25 to-transparent"
      />
      <div
        aria-hidden="true"
        className="pointer-events-none absolute left-1/2 -top-40 -z-10 h-72 w-[600px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(255_85_0/0.07),transparent_70%)] [html[data-theme=light]_&]:bg-[radial-gradient(ellipse_at_center,rgb(255_85_0/0.1),transparent_70%)]"
      />

      <div className="mx-auto max-w-content px-5 pt-10 pb-[max(1.25rem,env(safe-area-inset-bottom))] sm:px-6 md:px-10 md:pt-12 md:pb-7">
        {/* ── Main Top Grid ──────────────────────────────────────────────── */}
        <div className="grid gap-7 lg:grid-cols-[minmax(0,1.2fr)_minmax(0,2fr)] lg:gap-12">
          <FooterBrandCol downloadHref={downloadHref} />
          <FooterNavGrid />
        </div>

        {/* ── Large Unified Watermark ── */}
        <FooterWatermark />

        {/* ── Bottom Bar ─────────────────────────────────────────────────── */}
        <FooterBottomBar year={year} />
      </div>
    </footer>
  );
}
