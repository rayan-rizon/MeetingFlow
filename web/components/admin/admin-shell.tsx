"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useState } from "react";
import {
  ArrowLeft,
  BadgePercent,
  History,
  HeartPulse,
  LayoutGrid,
  Layers,
  Menu,
  ShieldHalf,
  Users,
  X,
  type LucideIcon,
} from "lucide-react";
import { BrandLogo } from "@/components/brand-logo";
import { StatusPill } from "@/components/ui/primitives";
import { cn } from "@/lib/utils";

type NavItem = { name: string; href: string; icon: LucideIcon; exact?: boolean };

const nav: NavItem[] = [
  { name: "Overview", href: "/admin", icon: LayoutGrid, exact: true },
  { name: "Users", href: "/admin/users", icon: Users },
  { name: "Plans", href: "/admin/plans", icon: Layers },
  { name: "Promo codes", href: "/admin/promo-codes", icon: BadgePercent },
  { name: "Sessions", href: "/admin/sessions", icon: History },
  { name: "Health & AI cost", href: "/admin/health", icon: HeartPulse },
];

export function AdminShell({
  email,
  role,
  children,
}: {
  email: string;
  role: "admin" | "support";
  children: React.ReactNode;
}) {
  const pathname = usePathname();
  const [open, setOpen] = useState(false);

  const links = (
    <nav aria-label="Admin" className="space-y-1">
      {nav.map((item) => {
        const active = item.exact
          ? pathname === item.href
          : pathname === item.href || pathname.startsWith(`${item.href}/`);
        const Icon = item.icon;

        return (
          <Link
            key={item.href}
            href={item.href}
            onClick={() => setOpen(false)}
            aria-current={active ? "page" : undefined}
            className={cn(
              "relative flex items-center gap-3 rounded-xl px-3 py-2.5 text-[13px] font-medium transition-colors",
              active
                ? "border border-hairline bg-white/[0.06] text-ink"
                : "border border-transparent text-ink-tertiary hover:bg-white/[0.04] hover:text-ink-secondary",
            )}
          >
            {active ? (
              <span className="absolute left-0 top-1/2 h-4 w-0.5 -translate-y-1/2 rounded-full bg-brand-400" />
            ) : null}
            <Icon
              className={cn(
                "size-4 shrink-0",
                active ? "text-brand-400" : "text-ink-faint",
              )}
            />
            {item.name}
          </Link>
        );
      })}
    </nav>
  );

  const sidebar = (
    <div className="flex h-full flex-col gap-5 p-4">
      <BrandLogo
        href="/admin"
        className="flex items-center gap-2.5 px-2 py-1"
        iconClassName="size-7"
        textClassName="font-display text-[15px] font-bold tracking-tight text-ink"
      />

      <div className="rounded-xl border border-brand-400/25 bg-brand-400/[0.06] px-3 py-2.5">
        <div className="flex items-center gap-2">
          <ShieldHalf className="size-3.5 text-brand-300" />
          <span className="font-mono text-[10px] font-semibold uppercase tracking-[0.14em] text-brand-300">
            {role === "admin" ? "Admin" : "Support (read only)"}
          </span>
        </div>
        <p className="mt-1.5 truncate text-[11px] text-ink-tertiary">{email}</p>
      </div>

      {links}

      <div className="mt-auto">
        <Link
          href="/dashboard"
          className="flex items-center gap-2.5 rounded-xl px-3 py-2.5 text-[13px] font-medium text-ink-tertiary transition-colors hover:bg-white/[0.04] hover:text-ink-secondary"
        >
          <ArrowLeft className="size-4 text-ink-faint" />
          Back to app
        </Link>
      </div>
    </div>
  );

  return (
    <div className="min-h-screen bg-surface-base">
      <aside className="fixed inset-y-0 left-0 z-30 hidden w-(--sidebar-width) border-r border-hairline-subtle bg-surface-sunken lg:block">
        {sidebar}
      </aside>

      {open ? (
        <>
          <div
            onClick={() => setOpen(false)}
            className="fixed inset-0 z-40 bg-black/70 backdrop-blur-sm lg:hidden"
          />
          <aside className="fixed inset-y-0 left-0 z-50 w-(--sidebar-width) border-r border-hairline bg-surface-sunken lg:hidden">
            {sidebar}
          </aside>
        </>
      ) : null}

      <div className="lg:pl-(--sidebar-width)">
        <header className="sticky top-0 z-20 flex h-14 items-center gap-3 border-b border-hairline-subtle bg-surface-base/85 px-4 backdrop-blur-xl md:px-6">
          <button
            type="button"
            onClick={() => setOpen((value) => !value)}
            aria-label={open ? "Close navigation" : "Open navigation"}
            className="flex size-9 items-center justify-center rounded-lg border border-hairline bg-white/[0.04] text-ink lg:hidden"
          >
            {open ? <X className="size-4" /> : <Menu className="size-4" />}
          </button>

          <p className="flex-1 font-display text-[15px] font-semibold text-ink">
            Admin
          </p>

          {/* Standing reminder that these screens read other people's data. */}
          <StatusPill tone="warn">Live production data</StatusPill>
        </header>

        <main id="main" className="mx-auto max-w-content px-4 py-6 md:px-6 md:py-10">
          {children}
        </main>
      </div>
    </div>
  );
}
