"use client";

import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { useEffect, useMemo, useState, useSyncExternalStore } from "react";
import { AnimatePresence, motion } from "framer-motion";
import {
  Activity,
  ChevronRight,
  CreditCard,
  History,
  LayoutDashboard,
  LogOut,
  Menu,
  PanelLeft,
  ShieldCheck,
  UserRound,
  type LucideIcon,
} from "lucide-react";
import { BrandLogo } from "@/components/brand-logo";
import { GetAppButton } from "@/components/app/get-app-button";
import { Meter } from "@/components/ui/primitives";
import type { DownloadCta } from "@/lib/downloads";
import { createClient } from "@/lib/supabase/client";
import { cn } from "@/lib/utils";

export type ShellUser = {
  name: string;
  email: string;
  initials: string;
};

export type ShellPlan = {
  name: string;
  planId: string;
  isPaid: boolean;
  creditsUsed: number;
  creditLimit: number;
};

type NavItem = {
  name: string;
  href: string;
  icon: LucideIcon;
  /** Exact match only — otherwise `/dashboard` would light up on every child. */
  exact?: boolean;
};

// The context profile is edited in the desktop app, where it is read: keeping
// a second editor on the web meant two places to change the same record and no
// signal about which one the app had actually loaded.
const workspaceNav: NavItem[] = [
  { name: "Overview", href: "/dashboard", icon: LayoutDashboard, exact: true },
  { name: "Sessions", href: "/dashboard/sessions", icon: History },
  { name: "Usage", href: "/dashboard/usage", icon: Activity },
];

const accountNav: NavItem[] = [
  { name: "Billing", href: "/dashboard/billing", icon: CreditCard },
  { name: "Account", href: "/dashboard/profile", icon: UserRound },
];

/** Sentence-case group label, matching the admin sidebar. */
const GROUP_LABEL = "px-3 pb-1.5 text-[12px] font-medium text-ink-faint";

const COLLAPSE_KEY = "mf.app.sidebar-collapsed";
const WIDTH_OPEN = "264px";
const WIDTH_COLLAPSED = "60px";

/**
 * Collapsed state lives in a tiny external store rather than component state:
 * the preference is in localStorage, which the server cannot see, so rendering
 * from it directly would be a hydration mismatch and reading it in an effect
 * would be a setState-during-effect. Mirrors the admin shell deliberately —
 * the two panels should behave identically here.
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

/** Human label for the current route, used by the topbar and document title. */
function useCrumb(pathname: string) {
  return useMemo(() => {
    const all = [...workspaceNav, ...accountNav];
    const match = all
      .filter((item) =>
        item.exact ? pathname === item.href : pathname.startsWith(item.href),
      )
      .sort((a, b) => b.href.length - a.href.length)[0];
    return match?.name ?? "Overview";
  }, [pathname]);
}

function NavLink({
  item,
  pathname,
  rail = false,
  onNavigate,
}: {
  item: NavItem;
  pathname: string;
  rail?: boolean;
  onNavigate?: () => void;
}) {
  const active = item.exact
    ? pathname === item.href
    : pathname === item.href || pathname.startsWith(`${item.href}/`);
  const Icon = item.icon;

  return (
    <Link
      href={item.href}
      onClick={onNavigate}
      title={rail ? item.name : undefined}
      aria-current={active ? "page" : undefined}
      className={cn(
        "group relative flex items-center rounded-xl text-[13.5px] font-medium transition-colors duration-150",
        rail ? "size-10 justify-center" : "h-10 gap-3 px-3",
        active
          ? "text-ink"
          : "text-ink-tertiary hover:bg-white/[0.04] hover:text-ink-secondary",
      )}
    >
      {active ? (
        <motion.span
          layoutId={`app-nav-active-${rail ? "rail" : "wide"}`}
          className="absolute inset-0 rounded-xl bg-white/[0.07]"
          transition={{ type: "spring", stiffness: 420, damping: 34 }}
        />
      ) : null}
      {/* The orange bar marks the active row — the one place colour is spent in nav. */}
      {active ? (
        <span className="absolute start-0 top-1/2 h-4 w-0.5 -translate-y-1/2 rounded-full bg-brand-400" />
      ) : null}
      <Icon
        className={cn(
          "relative size-4 shrink-0 transition-colors",
          active ? "text-ink" : "text-ink-faint group-hover:text-ink-tertiary",
        )}
      />
      {rail ? (
        <span className="sr-only">{item.name}</span>
      ) : (
        <span className="relative truncate">{item.name}</span>
      )}
    </Link>
  );
}

function SidebarContent({
  pathname,
  plan,
  isAdmin,
  user,
  rail = false,
  onToggleRail,
  onSignOut,
  onNavigate,
}: {
  pathname: string;
  plan: ShellPlan;
  isAdmin: boolean;
  user: ShellUser;
  rail?: boolean;
  onToggleRail?: () => void;
  onSignOut: () => void;
  onNavigate?: () => void;
}) {
  return (
    <div className={cn("flex h-full flex-col gap-4", rail ? "p-2" : "p-3")}>
      <BrandLogo
        href="/dashboard"
        className={cn(
          "group flex min-w-0 items-center gap-2.5",
          rail ? "justify-center py-1.5" : "px-2 py-1.5",
        )}
        iconClassName="size-6 transition-transform duration-300 group-hover:scale-105"
        textClassName={cn(
          "font-display text-[14px] font-bold tracking-tight text-ink",
          rail && "hidden",
        )}
      />

      <nav aria-label="Workspace" className="space-y-1">
        {rail ? (
          <span aria-hidden="true" className="mx-auto block h-px w-5 bg-hairline" />
        ) : (
          <p className={GROUP_LABEL}>Workspace</p>
        )}
        {workspaceNav.map((item) => (
          <NavLink
            key={item.href}
            item={item}
            pathname={pathname}
            rail={rail}
            onNavigate={onNavigate}
          />
        ))}
      </nav>

      <nav aria-label="Account" className="space-y-1">
        {rail ? (
          <span aria-hidden="true" className="mx-auto block h-px w-5 bg-hairline" />
        ) : (
          <p className={GROUP_LABEL}>Account</p>
        )}
        {accountNav.map((item) => (
          <NavLink
            key={item.href}
            item={item}
            pathname={pathname}
            rail={rail}
            onNavigate={onNavigate}
          />
        ))}
        {isAdmin ? (
          <Link
            href="/admin"
            onClick={onNavigate}
            title={rail ? "Admin panel" : undefined}
            className={cn(
              "group flex items-center rounded-xl text-[13.5px] font-medium text-ink-tertiary transition-colors duration-150 hover:bg-white/[0.04] hover:text-ink-secondary",
              rail ? "size-10 justify-center" : "h-10 gap-3 px-3",
            )}
          >
            <ShieldCheck className="size-4 shrink-0 text-ink-faint group-hover:text-ink-tertiary" />
            {rail ? (
              <span className="sr-only">Admin panel</span>
            ) : (
              <>
                <span className="truncate">Admin panel</span>
                <ChevronRight className="ml-auto size-3.5 text-ink-faint transition-transform group-hover:translate-x-0.5" />
              </>
            )}
          </Link>
        ) : null}
      </nav>

      <div className="mt-auto space-y-4">
        {/* Plan: the tier and how much of it is left, always visible. One
            line and a meter; the header's download button stays the screen's
            only filled call to action. The rail keeps just the way in. */}
        {rail ? (
          <Link
            href="/dashboard/billing"
            onClick={onNavigate}
            title={plan.isPaid ? "Manage plan" : "Upgrade"}
            className="mx-auto grid size-9 place-items-center rounded-lg text-ink-tertiary transition-[color,background-color,scale] duration-150 ease-out hover:bg-white/[0.04] hover:text-ink active:scale-[0.96]"
          >
            <CreditCard className="size-4" />
            <span className="sr-only">
              {plan.isPaid ? "Manage plan" : "Upgrade"}
            </span>
          </Link>
        ) : (
          <div className="rounded-xl border border-hairline-subtle bg-white/[0.02] p-3">
            <div className="flex items-baseline justify-between gap-2">
              <span className="text-[13.5px] font-semibold text-ink">
                {plan.name} plan
              </span>
              <Link
                href="/dashboard/billing"
                onClick={onNavigate}
                className="text-[13px] font-medium text-brand-300 transition-colors hover:text-brand-200"
              >
                {plan.isPaid ? "Manage" : "Upgrade"}
              </Link>
            </div>
            <Meter
              label="Credits"
              used={plan.creditsUsed}
              limit={plan.creditLimit}
              className="mt-3"
            />
          </div>
        )}

        <div className="space-y-1 border-t border-hairline-subtle pt-3">
          {rail ? (
            <Link
              href="/dashboard/profile"
              onClick={onNavigate}
              title="Account settings"
              className="mx-auto grid size-9 place-items-center rounded-lg bg-white/[0.06] text-[10px] font-bold text-ink-secondary transition-[color,background-color,scale] duration-150 ease-out hover:bg-white/[0.1] hover:text-ink active:scale-[0.96]"
            >
              {user.initials}
              <span className="sr-only">Account settings</span>
            </Link>
          ) : (
            <Link
              href="/dashboard/profile"
              onClick={onNavigate}
              className="group flex items-center gap-3 rounded-xl px-3 py-2 transition-colors duration-150 hover:bg-white/[0.04]"
            >
              <span
                aria-hidden="true"
                className="grid size-8 shrink-0 place-items-center rounded-full bg-white/[0.07] text-[11px] font-bold text-ink-secondary"
              >
                {user.initials}
              </span>
              <span className="min-w-0 flex-1">
                <span className="block truncate text-[13px] font-medium text-ink">
                  {user.name}
                </span>
                <span className="block truncate text-[11.5px] text-ink-faint">
                  {user.email}
                </span>
              </span>
            </Link>
          )}

          {/* Sign out stays a visible row rather than hiding in the avatar
              menu; collapse shares its line so neither floats on its own. */}
          <div className={cn("flex items-center", rail ? "flex-col gap-0.5" : "justify-between")}>
            <button
              type="button"
              onClick={onSignOut}
              title={rail ? "Sign out" : undefined}
              className={cn(
                "group flex items-center rounded-xl text-[13.5px] font-medium text-ink-tertiary transition-[color,background-color,scale] duration-150 ease-out hover:bg-white/[0.04] hover:text-ink active:scale-[0.97]",
                rail ? "size-10 justify-center" : "h-10 gap-3 px-3",
              )}
            >
              <LogOut className="size-4 shrink-0 text-ink-faint transition-colors group-hover:text-ink-tertiary" />
              {rail ? <span className="sr-only">Sign out</span> : "Sign out"}
            </button>
            {onToggleRail ? (
              <button
                type="button"
                onClick={onToggleRail}
                aria-label={rail ? "Expand sidebar" : "Collapse sidebar"}
                title={rail ? "Expand sidebar" : "Collapse sidebar"}
                aria-expanded={!rail}
                className="hidden size-10 place-items-center rounded-xl text-ink-faint transition-[color,background-color,scale] duration-150 ease-out hover:bg-white/[0.04] hover:text-ink active:scale-[0.96] lg:grid"
              >
                <PanelLeft aria-hidden="true" className="size-4" />
              </button>
            ) : null}
          </div>
        </div>
      </div>
    </div>
  );
}

export function AppShell({
  user,
  plan,
  isAdmin,
  downloadCta,
  children,
}: {
  user: ShellUser;
  plan: ShellPlan;
  isAdmin: boolean;
  downloadCta: DownloadCta;
  children: React.ReactNode;
}) {
  const pathname = usePathname();
  const router = useRouter();
  const crumb = useCrumb(pathname);
  const [drawerOpen, setDrawerOpen] = useState(false);
  const [menuOpen, setMenuOpen] = useState(false);

  const collapsed = useSyncExternalStore(
    subscribeCollapsed,
    readCollapsed,
    () => false,
  );
  const toggleCollapsed = () => writeCollapsed(!collapsed);

  // The drawer closes from each link's own onNavigate rather than from a
  // pathname effect, so no state is written during an effect body.
  useEffect(() => {
    if (!menuOpen) return;
    const close = () => setMenuOpen(false);
    window.addEventListener("click", close);
    return () => window.removeEventListener("click", close);
  }, [menuOpen]);

  async function signOut() {
    const supabase = createClient();
    await supabase.auth.signOut();
    router.push("/");
    router.refresh();
  }

  return (
    <div
      className="min-h-screen bg-surface-base"
      style={
        {
          "--sidebar-width": collapsed ? WIDTH_COLLAPSED : WIDTH_OPEN,
        } as React.CSSProperties
      }
    >
      {/* ── Desktop sidebar ─────────────────────────────────────────────── */}
      <aside aria-label="Dashboard navigation" className="fixed inset-y-0 start-0 z-30 hidden w-(--sidebar-width) border-r border-hairline-subtle bg-surface-sunken transition-[width] duration-200 ease-out-expo lg:block">
        <SidebarContent
          pathname={pathname}
          plan={plan}
          isAdmin={isAdmin}
          user={user}
          rail={collapsed}
          onToggleRail={toggleCollapsed}
          onSignOut={signOut}
        />
      </aside>

      {/* ── Mobile drawer ───────────────────────────────────────────────── */}
      <AnimatePresence>
        {drawerOpen ? (
          <>
            <motion.div
              initial={{ opacity: 0 }}
              animate={{ opacity: 1 }}
              exit={{ opacity: 0 }}
              onClick={() => setDrawerOpen(false)}
              className="fixed inset-0 z-40 bg-black/70 backdrop-blur-sm lg:hidden"
            />
            <motion.aside
              aria-label="Dashboard navigation"
              initial={{ x: "-100%" }}
              animate={{ x: 0 }}
              exit={{ x: "-100%" }}
              transition={{ type: "spring", stiffness: 420, damping: 40 }}
              // Swipe left to dismiss: tracks 1:1 toward the edge, rubber-bands
              // the other way, and a flick closes it even when short. The exit
              // spring starts from the dragged position and inherits its velocity.
              drag="x"
              dragDirectionLock
              dragConstraints={{ left: 0, right: 0 }}
              dragElastic={{ left: 1, right: 0.04 }}
              dragMomentum={false}
              onDragEnd={(_, info) => {
                if (info.offset.x < -90 || info.velocity.x < -400) {
                  setDrawerOpen(false);
                }
              }}
              style={{ width: WIDTH_OPEN, touchAction: "pan-y" }}
              className="fixed inset-y-0 start-0 z-50 border-r border-hairline bg-surface-sunken pt-[env(safe-area-inset-top,0px)] pb-[env(safe-area-inset-bottom,0px)] lg:hidden"
            >
              <SidebarContent
                pathname={pathname}
                plan={plan}
                isAdmin={isAdmin}
                user={user}
                onSignOut={signOut}
                onNavigate={() => setDrawerOpen(false)}
              />
            </motion.aside>
          </>
        ) : null}
      </AnimatePresence>

      {/* ── Content column ──────────────────────────────────────────────── */}
      <div className="lg:ps-(--sidebar-width)">
        <header className="sticky top-0 z-20 flex h-12 items-center gap-3 border-b border-hairline-subtle bg-surface-base/85 px-4 backdrop-blur-xl md:px-6">
          <button
            type="button"
            onClick={() => setDrawerOpen(true)}
            aria-label="Open navigation"
            className="flex size-11 items-center justify-center rounded-lg border border-hairline bg-white/[0.04] text-ink transition-[scale] duration-150 ease-out active:scale-[0.96] lg:hidden"
          >
            <Menu className="size-4" />
          </button>

          <nav aria-label="Breadcrumb" className="min-w-0 flex-1">
            <ol className="flex items-center gap-1.5 text-[13px]">
              <li className="hidden text-ink-faint sm:block">Dashboard</li>
              <li aria-hidden="true" className="hidden text-ink-faint sm:block">
                <ChevronRight className="size-3.5" />
              </li>
              <li className="truncate font-display font-semibold text-ink">
                {crumb}
              </li>
            </ol>
          </nav>

          <GetAppButton cta={downloadCta} />

          {/* User menu */}
          <div className="relative">
            <button
              type="button"
              onClick={(event) => {
                event.stopPropagation();
                setMenuOpen((open) => !open);
              }}
              aria-haspopup="menu"
              aria-expanded={menuOpen}
              className="flex min-h-11 items-center gap-2 rounded-full border border-hairline bg-white/[0.04] py-1 ps-1 pe-2.5 transition-[color,background-color,border-color,scale] duration-150 ease-out active:scale-[0.96] hover:bg-white/[0.08]"
            >
              <span className="flex size-7 items-center justify-center rounded-full bg-brand-400 font-mono text-[11px] font-bold text-brand-fg">
                {user.initials}
              </span>
              <span className="hidden max-w-[9rem] truncate text-[13px] font-medium text-ink-secondary sm:block">
                {user.name}
              </span>
            </button>

            <AnimatePresence>
              {menuOpen ? (
                <motion.div
                  role="menu"
                  initial={{ opacity: 0, y: -6, scale: 0.97 }}
                  animate={{
                    opacity: 1,
                    y: 0,
                    scale: 1,
                    transition: { duration: 0.25, ease: [0.22, 1, 0.36, 1] },
                  }}
                  exit={{
                    opacity: 0,
                    y: -3,
                    scale: 0.99,
                    transition: { duration: 0.15, ease: [0.22, 1, 0.36, 1] },
                  }}
                  onClick={(event) => event.stopPropagation()}
                  className="absolute right-0 top-[calc(100%+0.5rem)] w-60 origin-top-right overflow-hidden rounded-xl border border-hairline bg-surface-overlay shadow-pop"
                >
                  <div className="border-b border-hairline-subtle px-4 py-3">
                    <p className="truncate text-[13px] font-semibold text-ink">
                      {user.name}
                    </p>
                    <p className="truncate text-xs text-ink-tertiary">
                      {user.email}
                    </p>
                  </div>
                  <div className="p-1.5">
                    <Link
                      href="/dashboard/profile"
                      role="menuitem"
                      className="flex items-center gap-2.5 rounded-lg px-3 py-2 text-[13px] text-ink-secondary transition-colors hover:bg-white/[0.06] hover:text-ink"
                    >
                      <UserRound className="size-4 text-ink-faint" />
                      Account settings
                    </Link>
                    <Link
                      href="/dashboard/billing"
                      role="menuitem"
                      className="flex items-center gap-2.5 rounded-lg px-3 py-2 text-[13px] text-ink-secondary transition-colors hover:bg-white/[0.06] hover:text-ink"
                    >
                      <CreditCard className="size-4 text-ink-faint" />
                      Billing
                    </Link>
                    {isAdmin ? (
                      <Link
                        href="/admin"
                        role="menuitem"
                        className="flex items-center gap-2.5 rounded-lg px-3 py-2 text-[13px] text-ink-secondary transition-colors hover:bg-white/[0.06] hover:text-ink"
                      >
                        <ShieldCheck className="size-4 text-ink-faint" />
                        Admin panel
                      </Link>
                    ) : null}
                    <button
                      type="button"
                      role="menuitem"
                      onClick={signOut}
                      className="flex w-full items-center gap-2.5 rounded-lg px-3 py-2 text-left text-[13px] text-ink-secondary transition-colors hover:bg-danger-dim hover:text-danger"
                    >
                      <LogOut className="size-4 text-ink-faint" />
                      Sign out
                    </button>
                  </div>
                </motion.div>
              ) : null}
            </AnimatePresence>
          </div>
        </header>

        <main id="main" className="mf-app mx-auto max-w-[1440px] px-4 py-5 md:px-6 md:py-7">
          {children}
        </main>
      </div>
    </div>
  );
}
