import Link from "next/link";
import { BrandLogo } from "@/components/brand-logo";
import { StatusPill } from "@/components/ui/primitives";
import { getPrimaryDownloadHref } from "@/lib/downloads";

type FooterLink = { label: string; href: string; external?: boolean };

const columns: { title: string; links: FooterLink[] }[] = [
  {
    title: "Product",
    links: [
      { label: "How it works", href: "/#how-it-works" },
      { label: "Features", href: "/#features" },
      { label: "Use cases", href: "/#use-cases" },
      { label: "Pricing", href: "/pricing" },
      { label: "Changelog", href: "/changelog" },
    ],
  },
  {
    title: "Download",
    links: [
      { label: "All platforms", href: "/download" },
      { label: "macOS", href: "/download#mac" },
      { label: "Windows", href: "/download#windows" },
      { label: "System requirements", href: "/download#requirements" },
    ],
  },
  {
    title: "Account",
    links: [
      { label: "Sign in", href: "/sign-in" },
      { label: "Dashboard", href: "/dashboard" },
      { label: "Billing", href: "/dashboard/billing" },
      { label: "Reset password", href: "/reset-password" },
    ],
  },
  {
    title: "Company",
    links: [
      { label: "Contact", href: "/contact" },
      { label: "Security", href: "/security" },
      { label: "Privacy", href: "/privacy" },
      { label: "Terms", href: "/terms" },
    ],
  },
];

export function SiteFooter() {
  const downloadHref = getPrimaryDownloadHref();
  const year = new Date().getFullYear();

  return (
    <footer className="relative overflow-hidden border-t border-hairline-subtle bg-surface-sunken">
      <div
        aria-hidden="true"
        className="pointer-events-none absolute inset-x-0 top-0 h-px bg-gradient-to-r from-transparent via-brand-400/35 to-transparent"
      />

      <div className="mx-auto max-w-content px-6 py-16 md:px-10">
        <div className="grid gap-12 lg:grid-cols-[minmax(0,1.1fr)_minmax(0,2fr)]">
          {/* Brand + CTA */}
          <div className="max-w-sm">
            <BrandLogo
              className="flex items-center gap-2.5"
              iconClassName="size-8"
              textClassName="font-display text-[17px] font-bold tracking-tight text-ink"
            />
            <p className="mt-4 text-sm leading-relaxed text-ink-tertiary">
              A real-time meeting copilot for macOS, with Windows on the way.
              It listens, turns calls into live text, and drafts answers
              grounded in your own context — before the moment passes.
            </p>
            <Link
              href={downloadHref}
              className="mt-6 inline-flex h-11 items-center gap-2 rounded-full bg-brand-400 px-5 text-sm font-semibold text-brand-fg transition-colors hover:bg-brand-300"
            >
              Get Meeting Flow
            </Link>
          </div>

          {/* Link columns */}
          <div className="grid grid-cols-2 gap-8 sm:grid-cols-4">
            {columns.map((column) => (
              <nav key={column.title} aria-label={column.title}>
                <h2 className="mf-eyebrow mb-4">{column.title}</h2>
                <ul className="space-y-2.5">
                  {column.links.map((link) => (
                    <li key={`${column.title}-${link.label}`}>
                      {link.external ? (
                        <a
                          href={link.href}
                          target="_blank"
                          rel="noreferrer"
                          className="text-[13px] text-ink-tertiary transition-colors hover:text-brand-300"
                        >
                          {link.label}
                        </a>
                      ) : (
                        <Link
                          href={link.href}
                          className="text-[13px] text-ink-tertiary transition-colors hover:text-brand-300"
                        >
                          {link.label}
                        </Link>
                      )}
                    </li>
                  ))}
                </ul>
              </nav>
            ))}
          </div>
        </div>

        <div className="mt-14 flex flex-col items-center justify-between gap-4 border-t border-hairline-subtle pt-8 sm:flex-row">
          <p className="text-[13px] text-ink-faint">
            © {year} Meeting Flow. All rights reserved.
          </p>
          <div className="flex items-center gap-3">
            <StatusPill tone="ok" pulse>
              All systems operational
            </StatusPill>
          </div>
        </div>
      </div>
    </footer>
  );
}
