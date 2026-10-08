"use client";

import Link from "next/link";
import { ArrowRight } from "lucide-react";
import { BrandLogo } from "@/components/brand-logo";
import { AppleIcon } from "@/components/ui/platform-icons";
import { SparkleIcon } from "@/components/ui/sparkle-icon";
import { getPrimaryDownloadHref } from "@/lib/downloads";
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
      { label: "Live Copilot", href: "/#features" },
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
      { label: "Windows", href: "/download#windows", badge: "Soon", badgeTone: "soon" },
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
      { label: "Help & troubleshooting", href: "/help" },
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
      className="flex size-8 items-center justify-center rounded-lg border border-white/[0.05] bg-white/[0.03] text-ink-tertiary transition-all duration-200 hover:border-white/[0.06] hover:bg-white/[0.08] hover:text-white active:scale-95"
    >
      {children}
    </a>
  );
}

function FooterSocialLinks() {
  return (
    <div className="flex items-center gap-1.5">
      <SocialIconLink href="https://github.com" label="GitHub">
        <svg
          viewBox="0 0 24 24"
          width="14"
          height="14"
          fill="currentColor"
          aria-hidden="true"
        >
          <path d="M12 2C6.477 2 2 6.484 2 12.017c0 4.425 2.865 8.18 6.839 9.504.5.092.682-.217.682-.483 0-.237-.008-.868-.013-1.703-2.782.605-3.369-1.343-3.369-1.343-.454-1.158-1.11-1.466-1.11-1.466-.908-.62.069-.608.069-.608 1.003.07 1.53 1.032 1.53 1.032.892 1.53 2.341 1.088 2.91.832.092-.647.35-1.088.636-1.338-2.22-.253-4.555-1.113-4.555-4.951 0-1.093.39-1.988 1.029-2.688-.103-.253-.446-1.272.098-2.65 0 0 .84-.27 2.75 1.026A9.564 9.564 0 0 1 12 6.844c.85.004 1.705.115 2.504.337 1.909-1.296 2.747-1.027 2.747-1.027.546 1.379.202 2.398.1 2.651.64.7 1.028 1.595 1.028 2.688 0 3.848-2.339 4.695-4.566 4.943.359.309.678.92.678 1.855 0 1.338-.012 2.419-.012 2.747 0 .268.18.58.688.482A10.019 10.019 0 0 0 22 12.017C22 6.484 17.522 2 12 2Z" />
        </svg>
      </SocialIconLink>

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
  brand: "border-brand-400/25 bg-brand-400/10 text-brand-200",
  neutral: "border-white/[0.09] bg-white/[0.04] text-ink-secondary",
  soon: "border-white/[0.07] bg-transparent text-ink-tertiary",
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
        "inline-flex h-[18px] shrink-0 items-center gap-1 rounded-full border px-2 text-[10.5px] leading-none font-medium whitespace-nowrap",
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
    <div className="flex flex-col items-start">
      <div className="flex items-center gap-2.5">
        <BrandLogo
          href="/"
          className="group flex items-center gap-2"
          iconClassName="h-6.5 w-6.5 shrink-0 transition-transform duration-300 group-hover:scale-105"
          textClassName="font-display text-[16px] font-bold tracking-tight text-ink group-hover:text-white transition-colors"
        />
        <FooterBadge tone="brand" className="mf-sheen h-5 gap-1.5 px-2.5 text-[11px]">
          <SparkleIcon className="size-3.5" />
          Copilot
        </FooterBadge>
      </div>

      <p className="mt-3 max-w-sm text-[13px] leading-relaxed text-ink-secondary">
        Real-time meeting intelligence for high-stakes calls. Streaming
        transcription with an on-device option, and stealth AI replies
        grounded in your context before the pause happens.
      </p>

      {/* Quick CTA button & Social row */}
      <div className="mt-4 flex flex-wrap items-center gap-3">
        <Link
          href={downloadHref}
          className="group relative inline-flex h-8 items-center gap-1.5 overflow-hidden rounded-full bg-brand-400 px-3.5 text-[12px] font-bold text-brand-fg shadow-btn-3d transition-all duration-200 hover:bg-brand-hover hover:shadow-btn-3d-hover hover:scale-[1.02] active:scale-[0.98] active:shadow-btn-3d-active"
        >
          <span
            aria-hidden="true"
            className="pointer-events-none absolute inset-0 -translate-x-full rounded-full bg-gradient-to-r from-transparent via-white/30 to-transparent transition-transform duration-500 group-hover:translate-x-full"
          />
          <AppleIcon size={13} />
          <span>Get Meeting Flow</span>
          <ArrowRight className="size-2.5 transition-transform duration-200 group-hover:translate-x-0.5" />
        </Link>

        <FooterSocialLinks />
      </div>
    </div>
  );
}

function FooterNavGrid() {
  return (
    <div className="grid grid-cols-2 gap-6 sm:grid-cols-4 lg:gap-7">
      {navigation.map((group) => (
        <nav key={group.title} aria-label={group.title} className="flex flex-col">
          <h3 className="font-mono text-[10.5px] font-semibold uppercase tracking-[0.16em] text-white/90">
            {group.title}
          </h3>
          <ul className="mt-3 space-y-2">
            {group.links.map((link) => (
              <li key={`${group.title}-${link.label}`}>
                {link.external ? (
                  <a
                    href={link.href}
                    target="_blank"
                    rel="noreferrer"
                    className="group inline-flex items-center gap-2 text-[12.5px] text-ink-tertiary transition-colors duration-150 hover:text-white"
                  >
                    <span className="whitespace-nowrap">{link.label}</span>
                    {link.badge ? (
                      <FooterBadge tone={link.badgeTone}>{link.badge}</FooterBadge>
                    ) : null}
                  </a>
                ) : (
                  <Link
                    href={link.href}
                    className="group inline-flex items-center gap-2 text-[12.5px] text-ink-tertiary transition-colors duration-150 hover:text-white"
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

function FooterWatermark() {
  return (
    <div
      aria-hidden="true"
      className="pointer-events-none mt-2 mb-0 flex select-none items-center justify-center overflow-hidden"
    >
      <span
        className="relative font-display text-[clamp(3.2rem,12.5vw,9.5rem)] font-black tracking-[-0.04em] bg-gradient-to-b from-white/[0.18] via-white/[0.08] to-transparent bg-clip-text text-transparent leading-none whitespace-nowrap will-change-transform motion-safe:animate-glow-breathe"
      >
        MEETING FLOW
      </span>
    </div>
  );
}

function FooterBottomBar({ year }: { year: number }) {
  return (
    <div className="flex flex-col items-center justify-between gap-3 border-t border-white/[0.035] pt-3 sm:flex-row">
      <div className="flex flex-wrap items-center gap-x-3.5 gap-y-1 text-center sm:text-left">
        <p className="text-[12px] text-ink-tertiary">
          © {year} Meeting Flow, Inc. All rights reserved.
        </p>
        <div className="hidden items-center gap-2.5 text-[11.5px] text-ink-faint sm:flex">
          <span>·</span>
          <Link href="/privacy" className="hover:text-white transition-colors">
            Privacy
          </Link>
          <span>·</span>
          <Link href="/terms" className="hover:text-white transition-colors">
            Terms
          </Link>
          <span>·</span>
          <Link href="/security" className="hover:text-white transition-colors">
            Security
          </Link>
        </div>
      </div>
    </div>
  );
}

export function SiteFooter() {
  const downloadHref = getPrimaryDownloadHref();
  const year = new Date().getFullYear();

  return (
    <footer className="relative isolate overflow-hidden border-t border-white/[0.035] bg-[#000000] text-ink">
      {/* ── Ambient lighting top seam ────────────────────────────────────── */}
      <div
        aria-hidden="true"
        className="pointer-events-none absolute inset-x-0 top-0 h-px bg-gradient-to-r from-transparent via-brand-400/25 to-transparent"
      />
      <div
        aria-hidden="true"
        className="pointer-events-none absolute left-1/2 -top-40 -z-10 h-72 w-[600px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(255_85_0/0.07),transparent_70%)]"
      />

      <div className="mx-auto max-w-content px-6 pt-10 pb-6 md:pt-12 md:pb-7 md:px-10">
        {/* ── Main Top Grid ──────────────────────────────────────────────── */}
        <div className="grid gap-8 lg:grid-cols-[minmax(0,1.2fr)_minmax(0,2fr)] lg:gap-12">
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
