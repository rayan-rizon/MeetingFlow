"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useEffect, useMemo, useState } from "react";
import { AnimatePresence, motion } from "framer-motion";
import {
  CreditCard,
  LayoutDashboard,
  Menu,
  MonitorDown,
  Settings2,
  UserRound,
  X,
} from "lucide-react";
import { AuthButton } from "@/components/app/auth-button";
import { BrandLogo } from "@/components/brand-logo";
import { appConfig } from "@/lib/config";
import { cn } from "@/lib/utils";

type NavItem = {
  name: string;
  href: string;
  icon?: React.ComponentType<{ className?: string }>;
};

const visitorNav: NavItem[] = [
  { name: "Software", href: "/#software" },
  { name: "Features", href: "/#features" },
  { name: "How it works", href: "/#how-it-works" },
  { name: "Use cases", href: "/#use-cases" },
  { name: "Pricing", href: "/pricing" },
];

const userNav: NavItem[] = [
  { name: "Dashboard", href: "/dashboard", icon: LayoutDashboard },
  { name: "Setup", href: "/dashboard/setup", icon: Settings2 },
  { name: "Billing", href: "/dashboard/billing", icon: CreditCard },
  { name: "Account", href: "/dashboard/profile", icon: UserRound },
];

function getHash(href: string) {
  return href.includes("#") ? href.split("#")[1] : undefined;
}

export function TopNav({ isAuthenticated }: { isAuthenticated: boolean }) {
  const pathname = usePathname();
  const [currentHash, setCurrentHash] = useState("");
  const [mobileOpen, setMobileOpen] = useState(false);
  const [isScrolled, setIsScrolled] = useState(false);

  const navItems = useMemo(() => (isAuthenticated ? userNav : visitorNav), [isAuthenticated]);

  const primaryDownloadHref =
    appConfig.downloads.mac !== "#"
      ? appConfig.downloads.mac
      : appConfig.downloads.windows !== "#"
        ? appConfig.downloads.windows
        : isAuthenticated
          ? "/dashboard"
          : "/sign-in";

  const isExternalDownload = primaryDownloadHref.startsWith("http");

  useEffect(() => {
    if (typeof window === "undefined") return;

    const sync = () => {
      setCurrentHash(window.location.hash);
      setIsScrolled(window.scrollY > 16);
    };

    sync();
    window.addEventListener("hashchange", sync);
    window.addEventListener("scroll", sync, { passive: true });

    return () => {
      window.removeEventListener("hashchange", sync);
      window.removeEventListener("scroll", sync);
    };
  }, [pathname]);

  useEffect(() => {
    setMobileOpen(false);
  }, [pathname]);

  if (pathname === "/auth" || pathname === "/reset-password") {
    return null;
  }

  function isActive(href: string) {
    if (href.includes("#")) {
      const [targetPath, targetHash] = href.split("#");
      return pathname === (targetPath || "/") && currentHash === `#${targetHash}`;
    }

    if (href === "/dashboard") return pathname === "/dashboard";
    return pathname === href || pathname.startsWith(`${href}/`);
  }

  function handleNavClick(event: React.MouseEvent<HTMLAnchorElement>, item: NavItem) {
    const hash = getHash(item.href);
    if (!hash) return;

    event.preventDefault();
    window.history.pushState(null, "", item.href);
    setCurrentHash(`#${hash}`);
    setMobileOpen(false);

    const target = document.getElementById(hash);
    if (target) {
      window.scrollTo({
        top: target.getBoundingClientRect().top + window.scrollY - 104,
        behavior: "smooth",
      });
    }
  }

  return (
    <>
      <motion.header
        initial={{ y: -24, opacity: 0 }}
        animate={{ y: 0, opacity: 1 }}
        transition={{ duration: 0.45, ease: [0.16, 1, 0.3, 1] }}
        className="fixed inset-x-0 top-3 z-50 px-4 md:px-6"
      >
        <div
          className={cn(
            "mx-auto flex h-[68px] max-w-7xl items-center justify-between rounded-[1.35rem] border px-4 shadow-2xl transition-all duration-300 md:px-5",
            isScrolled
              ? "border-white/12 bg-[#070707]/88 shadow-black/45 backdrop-blur-2xl"
              : "border-white/10 bg-[#080806]/68 shadow-black/30 backdrop-blur-xl"
          )}
        >
          <BrandLogo
            href={isAuthenticated ? "/dashboard" : "/"}
            className="group flex min-w-0 items-center gap-2.5 rounded-full pr-2 font-display text-xl font-black tracking-normal text-white"
            iconClassName="h-8 w-8 shrink-0 transition-transform group-hover:scale-105"
            textClassName="text-base font-black text-white sm:text-xl"
          />

          <nav className="hidden items-center gap-1 rounded-full border border-white/[0.07] bg-black/20 p-1 md:flex">
            {navItems.map((item) => {
              const Icon = item.icon;
              const active = isActive(item.href);

              return (
                <Link
                  key={item.href}
                  href={item.href}
                  onClick={(event) => handleNavClick(event, item)}
                  className={cn(
                    "group relative inline-flex h-10 items-center gap-2 overflow-hidden rounded-full px-3.5 text-sm font-bold tracking-normal transition-colors",
                    active
                      ? "bg-[#fed104] text-[#160f00] shadow-[0_0_22px_rgba(254,209,4,0.22)]"
                      : "text-slate-300 hover:bg-white/[0.08] hover:text-white"
                  )}
                >
                  {Icon && <Icon className="h-4 w-4" />}
                  <span>{item.name}</span>
                </Link>
              );
            })}
          </nav>

          <div className="flex items-center gap-2">
            <Link
              href={primaryDownloadHref}
              target={isExternalDownload ? "_blank" : undefined}
              rel={isExternalDownload ? "noreferrer" : undefined}
              className="hidden h-11 items-center gap-2 rounded-full bg-[#fed104] px-5 text-sm font-black text-[#160f00] shadow-[0_0_28px_rgba(254,209,4,0.26)] transition-transform hover:scale-[1.03] active:scale-[0.98] lg:inline-flex"
            >
              <MonitorDown className="h-4 w-4" />
              Download
            </Link>

            <div className="hidden md:block">
              <AuthButton isAuthenticated={isAuthenticated} />
            </div>

            <button
              type="button"
              onClick={() => setMobileOpen((open) => !open)}
              className="flex h-11 w-11 items-center justify-center rounded-full border border-white/10 bg-white/[0.06] text-white transition-colors hover:bg-white/[0.1] md:hidden"
              aria-label={mobileOpen ? "Close menu" : "Open menu"}
            >
              {mobileOpen ? <X className="h-5 w-5" /> : <Menu className="h-5 w-5" />}
            </button>
          </div>
        </div>
      </motion.header>

      <AnimatePresence>
        {mobileOpen && (
          <motion.div
            initial={{ opacity: 0, y: -12, scale: 0.98 }}
            animate={{ opacity: 1, y: 0, scale: 1 }}
            exit={{ opacity: 0, y: -12, scale: 0.98 }}
            transition={{ duration: 0.18 }}
            className="fixed inset-x-0 top-[86px] z-40 px-4 md:hidden"
          >
            <div className="overflow-hidden rounded-[1.35rem] border border-white/10 bg-[#070707] shadow-2xl shadow-black/60">
              <nav className="grid gap-1 p-3">
                {navItems.map((item) => {
                  const Icon = item.icon;
                  return (
                    <Link
                      key={item.href}
                      href={item.href}
                      onClick={(event) => handleNavClick(event, item)}
                      className={cn(
                        "flex items-center gap-3 rounded-2xl px-4 py-3 text-sm font-bold transition-colors",
                        isActive(item.href)
                          ? "bg-[#fed104] text-[#160f00]"
                          : "text-slate-200 hover:bg-white/[0.08] hover:text-white"
                      )}
                    >
                      {Icon && <Icon className="h-4 w-4" />}
                      {item.name}
                    </Link>
                  );
                })}
              </nav>
              <div className="grid gap-2 border-t border-white/10 p-3">
                <Link
                  href={primaryDownloadHref}
                  target={isExternalDownload ? "_blank" : undefined}
                  rel={isExternalDownload ? "noreferrer" : undefined}
                  className="inline-flex h-11 items-center justify-center gap-2 rounded-full bg-[#fed104] px-4 text-sm font-black text-[#160f00]"
                >
                  <MonitorDown className="h-4 w-4" />
                  Download
                </Link>
                <AuthButton isAuthenticated={isAuthenticated} />
              </div>
            </div>
          </motion.div>
        )}
      </AnimatePresence>
      <div className="h-[92px]" />
    </>
  );
}
