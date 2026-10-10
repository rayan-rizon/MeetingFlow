"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useState, useSyncExternalStore } from "react";
import { motion } from "framer-motion";
import {
  ArrowLeft,
  BadgePercent,
  HeartPulse,
  History,
  Layers,
  LayoutGrid,
  Menu,
  PanelLeft,
  ShieldCheck,
  Users,
  X,
  type LucideIcon,
  ShieldAlert,
} from "lucide-react";
import { BrandLogo } from "@/components/brand-logo";
import { cn } from "@/lib/utils";

type NavItem = {
  name: string;
  href: string;
  icon: LucideIcon;
  hint: string;
  exact?: boolean;
};

/**
 * Grouped rather than flat.
 *
 * Six equal-weight links gave no clue which screen answers which question. The
 * grouping is by the question an operator arrives with — "how are we doing",
 * "who is this account", "what are we charging", "is anything broken" — so the
 * sidebar doubles as a map of the panel.
 */
const NAV: { label: string; items: NavItem[] }[] = [
  {
    label: "Signal",
    items: [
      {
        name: "Overview",
        href: "/admin",
        icon: LayoutGrid,
        hint: "Revenue, margin and consumption",
        exact: true,
      },
      {
        name: "Telemetry",
        href: "/admin/health",
        icon: HeartPulse,
        hint: "Availability and AI cost",
      },
    ],
  },
  {
    label: "Accounts",
    items: [
      {
        name: "Users",
        href: "/admin/users",
        icon: Users,
        hint: "Directory and entitlements",
      },
      {
        name: "Sessions",
        href: "/admin/sessions",
        icon: History,
        hint: "Every completed meeting",
      },
    ],
  },
  {
    label: "Commerce",
    items: [
      {
        name: "Plans",
        href: "/admin/plans",
        icon: Layers,
        hint: "Prices and limits",
      },
      {
        name: "Promo codes",
        href: "/admin/promo-codes",
        icon: BadgePercent,
        hint: "Discounts and redemptions",
      },
      {
        name: "Billing & abuse",
        href: "/admin/billing",
        icon: ShieldAlert,
        hint: "Failed payments, disputes, free-tier refusals",
      },
    ],
  },
];

const MICRO = "font-mono text-[11px] font-semibold uppercase tracking-[0.12em]";

const COLLAPSE_KEY = "mf.admin.sidebar-collapsed";
const WIDTH_OPEN = "264px";
const WIDTH_COLLAPSED = "60px";

/**
 * Collapsed state lives in a tiny external store rather than component state.
 *
 * The preference is in localStorage, which the server cannot see, so rendering
 * from it directly would be a hydration mismatch and reading it in an effect
 * would be a setState-during-effect. `useSyncExternalStore` is the shape React
 * provides for exactly this: a server snapshot of "expanded", the real value
 * on the client, and no extra render pass to reconcile them.
 */
let collapsedCache: boolean | null = null;
const collapsedListeners = new Set<() => void>();

function readCollapsed(): boolean {
  if (collapsedCache === null) {
    collapsedCache = window.localStorage.getItem(COLLAPSE_KEY) === "1";
  }
  return collapsedCache;
}

function subscribeCollapsed(onChange: () => void) {
  collapsedListeners.add(onChange);
  return () => {
    collapsedListeners.delete(onChange);
  };
}

function writeCollapsed(next: boolean) {
  collapsedCache = next;
  window.localStorage.setItem(COLLAPSE_KEY, next ? "1" : "0");
  for (const listener of collapsedListeners) listener();
}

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

  const collapsed = useSyncExternalStore(
    subscribeCollapsed,
    readCollapsed,
    () => false,
  );

  const toggleCollapsed = () => writeCollapsed(!collapsed);

  const current = NAV.flatMap((group) => group.items).find((item) =>
    item.exact ? pathname === item.href : pathname.startsWith(item.href),
  );

  // The drawer is always full width — a 60px icon rail on a phone would be a
  // worse target than the drawer it replaced.
  const sidebar = (rail: boolean) => (
    <div className={cn("flex h-full flex-col gap-4", rail ? "p-2" : "p-3")}>
      <BrandLogo
        href="/admin"
        className={cn(
          "flex min-w-0 items-center gap-2.5",
          rail ? "justify-center py-1.5" : "px-2 py-1.5",
        )}
        iconClassName="size-6"
        textClassName={cn(
          "font-display text-[14px] font-bold tracking-tight text-ink",
          rail && "hidden",
        )}
      />

      {rail ? (
        <div
          className="grid size-9 place-items-center self-center rounded-lg border border-brand-400/20 bg-brand-400/[0.05]"
        >
          <ShieldCheck aria-hidden="true" className="size-3.5 text-brand-300" />
          <span className="sr-only">
            {role === "admin" ? "Admin" : "Support, read only"} — {email}
          </span>
        </div>
      ) : (
        <div className="rounded-lg border border-brand-400/20 bg-brand-400/[0.05] px-2.5 py-2">
          <div className="flex items-center gap-1.5">
            <ShieldCheck aria-hidden="true" className="size-3 text-brand-300" />
            <span className={cn(MICRO, "text-brand-300")}>
              {role === "admin" ? "Admin" : "Support · read only"}
            </span>
          </div>
          <p className="mt-1 truncate text-[11px] text-ink-tertiary">{email}</p>
        </div>
      )}

      <nav aria-label="Admin" className={cn("flex-1", rail ? "space-y-3" : "space-y-5")}>
        {NAV.map((group) => (
          <div key={group.label} className="space-y-1">
            {rail ? (
              <span
                aria-hidden="true"
                className="mx-auto block h-px w-5 bg-hairline"
              />
            ) : (
              <p className={cn(MICRO, "px-2 pb-1 text-ink-faint")}>
                {group.label}
              </p>
            )}
            {group.items.map((item) => {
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
                  title={rail ? item.name : undefined}
                  className={cn(
                    "group relative flex items-center rounded-lg text-[12.5px] font-medium transition-colors duration-200",
                    rail ? "size-9 justify-center" : "gap-2.5 px-2.5 py-2",
                    active
                      ? "text-ink"
                      : "text-ink-tertiary hover:bg-white/[0.03] hover:text-ink-secondary",
                  )}
                >
                  {/*
                    Shared-layout highlight: one element moves between rows
                    rather than each row cross-fading its own background, so
                    switching sections reads as the selection travelling.
                    `layoutId` is scoped per rail/expanded tree because both
                    render at once on desktop and would otherwise fight over
                    the same shared element.
                  */}
                  {active ? (
                    <motion.span
                      layoutId={`admin-nav-active-${rail ? "rail" : "wide"}`}
                      className="absolute inset-0 rounded-lg border border-hairline bg-white/[0.06]"
                      transition={{ type: "spring", stiffness: 420, damping: 34 }}
                    />
                  ) : null}
                  {active ? (
                    <span
                      aria-hidden="true"
                      className="absolute start-0 top-1/2 h-4 w-0.5 -translate-y-1/2 rounded-full bg-brand-400"
                    />
                  ) : null}
                  <Icon
                    aria-hidden="true"
                    className={cn(
                      "relative size-3.5 shrink-0 transition-colors",
                      active ? "text-brand-400" : "text-ink-faint",
                    )}
                  />
                  {rail ? (
                    <span className="sr-only">{item.name}</span>
                  ) : (
                    <span className="relative min-w-0 flex-1">
                      <span className="block truncate">{item.name}</span>
                      <span className="block truncate text-[10px] text-ink-faint">
                        {item.hint}
                      </span>
                    </span>
                  )}
                </Link>
              );
            })}
          </div>
        ))}
      </nav>

      {/* Collapse sits at the foot of the rail, with "Back to app": both are
          things you reach for on the way out, and neither should compete with
          the logo for the top of the panel. */}
      <div className={cn("mt-auto space-y-1 border-t border-hairline-subtle pt-2")}>
        <button
          type="button"
          onClick={toggleCollapsed}
          aria-label={rail ? "Expand sidebar" : "Collapse sidebar"}
          title={rail ? "Expand sidebar" : "Collapse sidebar"}
          aria-expanded={!rail}
          className={cn(
            "group hidden items-center justify-center rounded-lg text-ink-tertiary transition-[color,background-color,border-color,scale] duration-150 ease-out active:scale-[0.96] hover:bg-white/[0.03] hover:text-ink lg:flex",
            rail ? "size-9 justify-center" : "h-8 w-full py-1.5",
          )}
        >
          <PanelLeft
            aria-hidden="true"
            className="size-3.5 text-ink-tertiary transition-colors group-hover:text-ink"
          />
          <span className="sr-only">
            {rail ? "Expand sidebar" : "Collapse sidebar"}
          </span>
        </button>

        <Link
          href="/dashboard"
          title={rail ? "Back to app" : undefined}
          className={cn(
            "flex items-center rounded-lg text-[12.5px] font-medium text-ink-tertiary transition-colors hover:bg-white/[0.03] hover:text-ink-secondary",
            rail ? "size-9 justify-center" : "gap-2.5 px-2.5 py-2",
          )}
        >
          <ArrowLeft aria-hidden="true" className="size-3.5 text-ink-faint" />
          {rail ? <span className="sr-only">Back to app</span> : "Back to app"}
        </Link>
      </div>
    </div>
  );

  return (
    <div
      className="min-h-screen bg-surface-base"
      style={
        {
          "--sidebar-width": collapsed ? WIDTH_COLLAPSED : WIDTH_OPEN,
        } as React.CSSProperties
      }
    >
      <aside aria-label="Admin navigation" className="fixed inset-y-0 start-0 z-30 hidden w-(--sidebar-width) border-r border-hairline-subtle bg-surface-sunken transition-[width] duration-200 ease-out-expo lg:block">
        {sidebar(collapsed)}
      </aside>

      {open ? (
        <>
          <button
            type="button"
            aria-label="Close navigation"
            onClick={() => setOpen(false)}
            className="fixed inset-0 z-40 bg-black/70 backdrop-blur-sm lg:hidden"
          />
          <aside
            aria-label="Admin navigation"
            className="fixed inset-y-0 start-0 z-50 border-r border-hairline bg-surface-sunken pt-[env(safe-area-inset-top,0px)] pb-[env(safe-area-inset-bottom,0px)] lg:hidden"
            style={{ width: WIDTH_OPEN }}
          >
            {sidebar(false)}
          </aside>
        </>
      ) : null}

      <div className="lg:ps-(--sidebar-width)">
        <header className="sticky top-0 z-20 flex h-12 items-center gap-3 border-b border-hairline-subtle bg-surface-base/85 px-4 backdrop-blur-xl md:px-6">
          <button
            type="button"
            onClick={() => setOpen((value) => !value)}
            aria-label={open ? "Close navigation" : "Open navigation"}
            className="grid size-8 place-items-center rounded-md border border-hairline bg-white/[0.04] text-ink transition-[scale] duration-150 ease-out active:scale-[0.96] lg:hidden"
          >
            {open ? <X className="size-3.5" /> : <Menu className="size-3.5" />}
          </button>

          {/* Breadcrumb rather than a static "Admin": on a panel this dense,
              the header is the only thing that says which screen you are on
              once you have scrolled past its title. */}
          <p className={cn(MICRO, "flex flex-1 items-center gap-2 text-ink-faint")}>
            <span>Admin</span>
            {current ? (
              <>
                <span aria-hidden="true">/</span>
                <span className="text-ink-secondary">{current.name}</span>
              </>
            ) : null}
          </p>

          {/* Standing reminder that these screens read other people's data. */}
          <span
            className={cn(
              MICRO,
              "inline-flex items-center gap-1.5 rounded-full border border-warn/25 bg-warn-dim px-2.5 py-1 text-warn",
            )}
          >
            <span className="relative flex size-1.5" aria-hidden="true">
              <span className="absolute inline-flex size-full animate-ping rounded-full bg-current opacity-70" />
              <span className="relative inline-flex size-1.5 rounded-full bg-current" />
            </span>
            <span className="hidden sm:inline">Live production data</span>
            <span className="sm:hidden">Live</span>
          </span>
        </header>

        <main id="main" className="mx-auto max-w-[1440px] px-4 py-5 md:px-6 md:py-7">
          {children}
        </main>
      </div>
    </div>
  );
}
