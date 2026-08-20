import Link from "next/link";
import type { Metadata } from "next";
import { ArrowRight, Compass, Home, LifeBuoy, MonitorDown } from "lucide-react";

export const metadata: Metadata = {
  title: "Page not found",
  robots: { index: false, follow: true },
};

const destinations = [
  {
    href: "/",
    icon: Home,
    title: "Home",
    body: "What Meeting Flow does and how it works.",
  },
  {
    href: "/download",
    icon: MonitorDown,
    title: "Download",
    body: "Get the desktop app for macOS. Windows is on the way.",
  },
  {
    href: "/pricing",
    icon: Compass,
    title: "Pricing",
    body: "Plans, credits and runtime limits.",
  },
  {
    href: "/contact",
    icon: LifeBuoy,
    title: "Support",
    body: "Tell us what you were looking for.",
  },
];

export default function NotFound() {
  return (
    <div className="relative isolate flex min-h-screen flex-col items-center justify-center overflow-hidden px-6 py-24">
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="absolute -top-40 left-1/2 h-[460px] w-[820px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(246_165_13/0.12),transparent_68%)]" />
        <div className="absolute inset-0 bg-lattice opacity-60" />
      </div>

      <div className="w-full max-w-2xl text-center">
        {/* The code itself is the graphic — no illustration needed. */}
        <p className="tabular font-display text-[clamp(4rem,14vw,8rem)] leading-none font-extrabold tracking-tighter text-transparent [-webkit-text-stroke:1px_var(--color-hairline-strong)]">
          404
        </p>

        <h1 className="mt-4 font-display text-2xl font-bold tracking-tight text-ink">
          That page isn&rsquo;t here
        </h1>
        <p className="mx-auto mt-3 max-w-md text-[14px] leading-relaxed text-ink-secondary">
          The link may be out of date, or the page may have moved. Here is where
          most people are heading.
        </p>

        <nav aria-label="Suggested pages" className="mt-10 grid gap-3 sm:grid-cols-2">
          {destinations.map(({ href, icon: Icon, title, body }) => (
            <Link
              key={href}
              href={href}
              className="group flex items-start gap-3 rounded-2xl border border-hairline-subtle bg-white/[0.02] p-4 text-left transition-colors duration-200 hover:border-hairline hover:bg-white/[0.05]"
            >
              <span className="mt-0.5 flex size-8 shrink-0 items-center justify-center rounded-lg border border-hairline-subtle bg-white/[0.03] text-ink-tertiary transition-colors group-hover:text-brand-300">
                <Icon className="size-4" />
              </span>
              <span className="min-w-0 flex-1">
                <span className="block text-[13px] font-semibold text-ink">
                  {title}
                </span>
                <span className="mt-0.5 block text-xs leading-relaxed text-ink-tertiary">
                  {body}
                </span>
              </span>
              <ArrowRight className="mt-1 size-3.5 shrink-0 text-ink-faint transition-transform group-hover:translate-x-0.5" />
            </Link>
          ))}
        </nav>
      </div>
    </div>
  );
}
