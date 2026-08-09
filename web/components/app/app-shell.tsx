"use client";

import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { useEffect, useMemo, useState } from "react";
import { AnimatePresence, motion } from "framer-motion";
import {
  Activity,
  ChevronRight,
  CreditCard,
  History,
  LayoutDashboard,
  LogOut,
  Menu,
  MonitorDown,
  ShieldHalf,
  SlidersHorizontal,
  UserRound,
  type LucideIcon,
} from "lucide-react";
import { BrandLogo } from "@/components/brand-logo";
import { Meter } from "@/components/ui/primitives";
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

const workspaceNav: NavItem[] = [
  { name: "Overview", href: "/dashboard", icon: LayoutDashboard, exact: true },
  { name: "Sessions", href: "/dashboard/sessions", icon: History },
  { name: "Context profile", href: "/dashboard/setup", icon: SlidersHorizontal },
  { name: "Usage", href: "/dashboard/usage", icon: Activity },
];

const accountNav: NavItem[] = [
  { name: "Billing", href: "/dashboard/billing", icon: CreditCard },
  { name: "Account", href: "/dashboard/profile", icon: UserRound },
];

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
  onNavigate,
}: {
  item: NavItem;
  pathname: string;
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
      aria-current={active ? "page" : undefined}
      className={cn(
        "group relative flex items-center gap-3 rounded-xl px-3 py-2.5 text-[13px] font-medium transition-colors duration-200",
        active
          ? "text-ink"
          : "text-ink-tertiary hover:bg-white/[0.04] hover:text-ink-secondary",
      )}
    >
      {active ? (
        <motion.span
          layoutId="app-nav-active"
          className="absolute inset-0 rounded-xl border border-hairline bg-white/[0.06]"
          transition={{ type: "spring", stiffness: 420, damping: 34 }}
        />
      ) : null}
      {/* Amber rail marks the active row — the one place colour is spent in nav. */}
      {active ? (
        <span className="absolute left-0 top-1/2 h-4 w-0.5 -translate-y-1/2 rounded-full bg-brand-400" />
      ) : null}
      <Icon
        className={cn(
          "relative size-4 shrink-0 transition-colors",
          active ? "text-brand-400" : "text-ink-faint group-hover:text-ink-tertiary",
        )}
      />
      <span className="relative truncate">{item.name}</span>
    </Link>
  );
}

function SidebarContent({
  pathname,
  plan,
  isAdmin,
  onNavigate,
}: {
  pathname: string;
  plan: ShellPlan;
  isAdmin: boolean;
  onNavigate?: () => void;
}) {
  return (
    <div className="flex h-full flex-col gap-5 p-4">
      <BrandLogo
        href="/dashboard"
        className="group flex items-center gap-2.5 px-2 py-1"
        iconClassName="size-7 transition-transform duration-300 group-hover:scale-105"
        textClassName="font-display text-[15px] font-bold tracking-tight text-ink"
      />

      <nav aria-label="Workspace" className="space-y-1">
        <p className="mf-eyebrow px-3 pb-2">Workspace</p>
        {workspaceNav.map((item) => (
          <NavLink
            key={item.href}
            item={item}
            pathname={pathname}
            onNavigate={onNavigate}
          />
        ))}
      </nav>

      <nav aria-label="Account" className="space-y-1">
        <p className="mf-eyebrow px-3 pb-2">Account</p>
        {accountNav.map((item) => (
          <NavLink
            key={item.href}
            item={item}
            pathname={pathname}
            onNavigate={onNavigate}
          />
        ))}
        {isAdmin ? (
          <Link
            href="/admin"
            onClick={onNavigate}
            className="group flex items-center gap-3 rounded-xl px-3 py-2.5 text-[13px] font-medium text-ink-tertiary transition-colors hover:bg-white/[0.04] hover:text-ink-secondary"
          >
            <ShieldHalf className="size-4 shrink-0 text-ink-faint group-hover:text-ink-tertiary" />
            <span className="truncate">Admin panel</span>
            <ChevronRight className="ml-auto size-3.5 text-ink-faint transition-transform group-hover:translate-x-0.5" />
          </Link>
        ) : null}
      </nav>

      <div className="mt-auto space-y-3">
        {/* Plan card: current tier and how much of it is left, always visible. */}
        <div className="rounded-2xl border border-hairline-subtle bg-white/[0.02] p-4">
          <div className="mb-3 flex items-center justify-between gap-2">
            <span className="font-display text-[13px] font-bold text-ink">
              {plan.name}
            </span>
            <span className="rounded-full border border-hairline bg-white/[0.04] px-2 py-0.5 font-mono text-[9px] font-semibold uppercase tracking-[0.14em] text-ink-tertiary">
              {plan.isPaid ? "Paid" : "Free"}
            </span>
          </div>
          <Meter
            label="Credits"
            used={plan.creditsUsed}
            limit={plan.creditLimit}
          />
          <Link
            href="/dashboard/billing"
            onClick={onNavigate}
            className="mt-4 flex h-9 w-full items-center justify-center rounded-lg bg-brand-400 text-xs font-bold text-brand-fg transition-colors hover:bg-brand-300"
          >
            {plan.isPaid ? "Manage plan" : "Upgrade"}
          </Link>
        </div>
      </div>
    </div>
  );
}

export function AppShell({
  user,
  plan,
  isAdmin,
  downloadHref,
  children,
}: {
  user: ShellUser;
  plan: ShellPlan;
  isAdmin: boolean;
  downloadHref: string;
  children: React.ReactNode;
}) {
  const pathname = usePathname();
  const router = useRouter();
  const crumb = useCrumb(pathname);
  const [drawerOpen, setDrawerOpen] = useState(false);
  const [menuOpen, setMenuOpen] = useState(false);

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
    <div className="min-h-screen bg-surface-base">
      {/* ── Desktop sidebar ─────────────────────────────────────────────── */}
      <aside className="fixed inset-y-0 left-0 z-30 hidden w-(--sidebar-width) border-r border-hairline-subtle bg-surface-sunken lg:block">
        <SidebarContent pathname={pathname} plan={plan} isAdmin={isAdmin} />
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
              initial={{ x: "-100%" }}
              animate={{ x: 0 }}
              exit={{ x: "-100%" }}
              transition={{ type: "spring", stiffness: 420, damping: 40 }}
              className="fixed inset-y-0 left-0 z-50 w-(--sidebar-width) border-r border-hairline bg-surface-sunken lg:hidden"
            >
              <SidebarContent
                pathname={pathname}
                plan={plan}
                isAdmin={isAdmin}
                onNavigate={() => setDrawerOpen(false)}
              />
            </motion.aside>
          </>
        ) : null}
      </AnimatePresence>

      {/* ── Content column ──────────────────────────────────────────────── */}
      <div className="lg:pl-(--sidebar-width)">
        <header className="sticky top-0 z-20 flex h-14 items-center gap-3 border-b border-hairline-subtle bg-surface-base/85 px-4 backdrop-blur-xl md:px-6">
          <button
            type="button"
            onClick={() => setDrawerOpen(true)}
            aria-label="Open navigation"
            className="flex size-9 items-center justify-center rounded-lg border border-hairline bg-white/[0.04] text-ink lg:hidden"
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

          <a
            href={downloadHref}
            {...(downloadHref.startsWith("http")
              ? { target: "_blank", rel: "noreferrer" }
              : {})}
            className="hidden h-9 items-center gap-2 rounded-lg border border-hairline bg-white/[0.04] px-3.5 text-[13px] font-medium text-ink-secondary transition-colors hover:bg-white/[0.08] hover:text-ink sm:inline-flex"
          >
            <MonitorDown className="size-4" />
            Get the app
          </a>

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
              className="flex items-center gap-2 rounded-full border border-hairline bg-white/[0.04] py-1 pl-1 pr-2.5 transition-colors hover:bg-white/[0.08]"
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
                  animate={{ opacity: 1, y: 0, scale: 1 }}
                  exit={{ opacity: 0, y: -6, scale: 0.97 }}
                  transition={{ duration: 0.14 }}
                  onClick={(event) => event.stopPropagation()}
                  className="absolute right-0 top-[calc(100%+0.5rem)] w-60 overflow-hidden rounded-xl border border-hairline bg-surface-overlay shadow-pop"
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
                        <ShieldHalf className="size-4 text-ink-faint" />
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

        <main id="main" className="mx-auto max-w-content px-4 py-6 md:px-6 md:py-10">
          {children}
        </main>
      </div>
    </div>
  );
}
