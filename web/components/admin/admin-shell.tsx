"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useState, useSyncExternalStore } from "react";
import { motion } from "framer-motion";
import {
  ArrowLeft,
  BadgePercent,
  HeartPulse,
  Monitor,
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
  RotateCcw,
} from "lucide-react";
import { BrandLogo } from "@/components/brand-logo";
import { ThemeToggle } from "@/components/site/theme-toggle";
import { cn } from "@/lib/utils";
import { useUnreadPurchases } from "@/components/admin/purchase-notifications";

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
    label: "Monitor",
    items: [
      {
        name: "Overview",
        href: "/admin",
        icon: LayoutGrid,
        hint: "Revenue, margin and consumption",
        exact: true,
      },
      {
        name: "Software",
        href: "/admin/software",
        icon: Monitor,
        hint: "Downloads, active app users and versions",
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
      {
        name: "Refunds",
        href: "/admin/refunds",
        icon: RotateCcw,
        hint: "Requests checked against the refund policy",
      },
    ],
  },
];

const MICRO = "font-sans text-[12px] font-medium";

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
  userId,
  email,
  role,
  children,
}: {
  userId: string;
  email: string;
  role: "admin" | "support";
  children: React.ReactNode;
}) {
  const routePath = usePathname();
  const unreadPurchases = useUnreadPurchases(userId);
  const [open, setOpen] = useState(false);
  // The route only changes once the next page has rendered on the server, so
  // a highlight that waited for it made every click look ignored. The clicked
  // item takes the highlight immediately; it is keyed to the path it was
  // clicked from, so it drops away by itself once the navigation lands.
  const [pending, setPending] = useState<{ href: string; from: string } | null>(null);
  const pathname = pending && pending.from === routePath ? pending.href : routePath;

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

      <nav aria-label="Admin" className={cn("flex-1", rail ? "space-y-4" : "space-y-6")}>
        {NAV.map((group) => (
          <div key={group.label} className="space-y-1">
            {rail ? (
              <span
                aria-hidden="true"
                className="mx-auto block h-px w-5 bg-hairline"
              />
            ) : (
              <p className={cn(MICRO, "px-3 pb-1.5 text-ink-faint")}>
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
                  onClick={(event) => {
                    setOpen(false);
                    const newTab = event.metaKey || event.ctrlKey || event.shiftKey || event.altKey;
                    if (!newTab && item.href !== routePath) {
                      setPending({ href: item.href, from: routePath });
                    }
                  }}
                  aria-current={active ? "page" : undefined}
                  // The one-line description lives in the hover title: under the
                  // name it doubled every row and was cut off on the longest.
                  title={rail ? `${item.name}: ${item.hint}` : item.hint}
                  aria-label={item.href === "/admin/billing" && unreadPurchases > 0
                    ? `${item.name}, ${unreadPurchases} unread payments`
                    : undefined}
                  className={cn(
                    "group relative flex items-center rounded-xl text-[13.5px] font-medium transition-colors duration-150",
                    rail ? "size-10 justify-center" : "h-10 gap-3 px-3",
                    active
                      ? "text-ink"
                      : "text-ink-tertiary hover:bg-white/[0.03] hover:text-ink-secondary [html[data-theme=light]_&]:hover:bg-black/[0.04]",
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
                      className="absolute inset-0 rounded-xl bg-white/[0.07] [html[data-theme=light]_&]:bg-black/[0.05]"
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
                      "relative size-4 shrink-0 transition-colors",
                      active ? "text-ink" : "text-ink-faint",
                    )}
                  />
                  {rail ? (
                    <span className="sr-only">{item.name}</span>
                  ) : (
                    <span className="relative min-w-0 flex-1 truncate">{item.name}</span>
                  )}
                  {item.href === "/admin/billing" && unreadPurchases > 0 ? (
                    <span
                      aria-hidden="true"
                      className={cn(
                        "relative inline-flex shrink-0 items-center gap-1 rounded-full bg-brand-400 px-1.5 py-0.5 text-[10px] font-bold tabular-nums text-black",
                        rail && "absolute -end-1 -top-1 px-1",
                      )}
                    >
                      {unreadPurchases > 99 ? "99+" : unreadPurchases}
                    </span>
                  ) : null}
                </Link>
              );
            })}
          </div>
        ))}
      </nav>

      {/* Footer: who is signed in, the way back to the app, and the collapse
          toggle — things you reach for on the way out, kept off the top of
          the panel and on shared lines so nothing floats on its own. */}
      <div className="mt-auto space-y-1 border-t border-hairline-subtle pt-3">
        {rail ? (
          <div
            title={`${role === "admin" ? "Admin" : "Support, read only"} · ${email}`}
            className="mx-auto grid size-9 place-items-center rounded-lg"
          >
            <ShieldCheck aria-hidden="true" className="size-4 text-ink-tertiary" />
            <span className="sr-only">
              {role === "admin" ? "Admin" : "Support, read only"}, {email}
            </span>
          </div>
        ) : (
          <div className="flex items-center gap-3 px-3 py-2">
            <span
              aria-hidden="true"
              className="grid size-8 shrink-0 place-items-center rounded-full bg-white/[0.07] [html[data-theme=light]_&]:bg-black/[0.06]"
            >
              <ShieldCheck className="size-3.5 text-ink-secondary" />
            </span>
            <span className="min-w-0 flex-1">
              <span className="block truncate text-[13px] font-medium text-ink">
                {role === "admin" ? "Admin" : "Support, read only"}
              </span>
              <span className="block truncate text-[11.5px] text-ink-faint">{email}</span>
            </span>
          </div>
        )}

        <div className={cn("flex items-center", rail ? "flex-col gap-0.5" : "justify-between")}>
          <Link
            href="/dashboard"
            title={rail ? "Back to app" : undefined}
            className={cn(
              "group flex items-center rounded-xl text-[13.5px] font-medium text-ink-tertiary transition-[color,background-color,scale] duration-150 ease-out hover:bg-white/[0.04] hover:text-ink [html[data-theme=light]_&]:hover:bg-black/[0.04] active:scale-[0.97]",
              rail ? "size-10 justify-center" : "h-10 gap-3 px-3",
            )}
          >
            <ArrowLeft aria-hidden="true" className="size-4 text-ink-faint transition-colors group-hover:text-ink-tertiary" />
            {rail ? <span className="sr-only">Back to app</span> : "Back to app"}
          </Link>
          <button
            type="button"
            onClick={toggleCollapsed}
            aria-label={rail ? "Expand sidebar" : "Collapse sidebar"}
            title={rail ? "Expand sidebar" : "Collapse sidebar"}
            aria-expanded={!rail}
            className="hidden size-10 place-items-center rounded-xl text-ink-faint transition-[color,background-color,scale] duration-150 ease-out hover:bg-white/[0.04] hover:text-ink [html[data-theme=light]_&]:hover:bg-black/[0.04] active:scale-[0.96] lg:grid"
          >
            <PanelLeft aria-hidden="true" className="size-4" />
          </button>
        </div>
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
            className="fixed inset-0 z-40 bg-black/70 [html[data-theme=light]_&]:bg-black/30 backdrop-blur-sm lg:hidden"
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
        <header className="sticky top-0 z-20 flex h-12 items-center gap-3 border-b border-hairline-subtle bg-surface-base/85 px-4 backdrop-blur-xl md:px-6 transform-gpu">
          <button
            type="button"
            onClick={() => setOpen((value) => !value)}
            aria-label={open ? "Close navigation" : "Open navigation"}
            className="relative grid size-8 place-items-center rounded-md border border-hairline bg-white/[0.04] text-ink transition-[scale] duration-150 ease-out active:scale-[0.96] hover:bg-white/[0.08] [html[data-theme=light]_&]:border-black/[0.1] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:shadow-xs lg:hidden"
          >
            {open ? <X className="size-3.5" /> : <Menu className="size-3.5" />}
            {unreadPurchases > 0 ? <span aria-hidden="true" className="absolute end-0 top-0 size-2 rounded-full bg-brand-400" /> : null}
          </button>

          {/* Breadcrumb rather than a static "Admin": on a panel this dense,
              the header is the only thing that says which screen you are on
              once you have scrolled past its title. */}
          <p className="flex flex-1 items-center gap-2 text-[13px] text-ink-tertiary">
            <span>Admin</span>
            {current ? (
              <>
                <span aria-hidden="true" className="text-ink-faint">/</span>
                <span className="font-medium text-ink">{current.name}</span>
              </>
            ) : null}
          </p>

          <div className="flex items-center gap-2.5">
            <ThemeToggle />

            {/* Standing reminder that these screens read other people's data.
                Quiet on purpose: it is always true, so it must not compete with
                the alerts on the page that actually need attention. */}
            <span
              title="These screens show live production data"
              className="inline-flex items-center gap-1.5 text-[12px] text-ink-tertiary"
            >
              <span aria-hidden="true" className="size-1.5 rounded-full bg-warn" />
              Production
            </span>
          </div>
        </header>

        <main id="main" className="mx-auto max-w-[1440px] px-4 py-5 md:px-6 md:py-7">
          {children}
        </main>
      </div>
    </div>
  );
}
