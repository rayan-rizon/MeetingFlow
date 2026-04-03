"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { motion } from "framer-motion";
import { AuthButton } from "@/components/app/auth-button";
import { cn } from "@/lib/utils";
import { appConfig } from "@/lib/config";

export function TopNav({
  isAuthenticated
}: {
  isAuthenticated: boolean;
}) {
  const pathname = usePathname();

  const appNavItems = [
    { name: "Pricing", href: "/pricing" },
    { name: "App", href: "/app" },
    { name: "Billing", href: "/app/billing" },
    { name: "Profile", href: "/app/profile" },
  ];

  const marketingNavItems = [
    { name: "Product", href: "/" },
    { name: "Features", href: "/#features" },
    { name: "Pricing", href: "/pricing" },
    { name: "Privacy", href: "/#privacy" },
  ];

  const navItems = isAuthenticated ? appNavItems : marketingNavItems;

  const primaryDownloadHref =
    appConfig.downloads.mac !== "#"
      ? appConfig.downloads.mac
      : appConfig.downloads.windows !== "#"
        ? appConfig.downloads.windows
        : null;

  const isExternalDownload = Boolean(primaryDownloadHref?.startsWith("http"));

  if (pathname === "/" || pathname === "/sign-in" || pathname === "/auth") {
    return null;
  }

  function isActive(href: string): boolean {
    if (href.includes("#")) return false;
    // exact match for root-level, prefix match for nested /app/*
    if (href === "/app") return pathname === "/app";
    return pathname === href || pathname.startsWith(href + "/");
  }

  return (
    <motion.header
      initial={{ y: -20, opacity: 0 }}
      animate={{ y: 0, opacity: 1 }}
      className="sticky top-0 z-50 border-b border-white/10 bg-black/60 shadow-xl backdrop-blur-xl"
    >
      <div className="mx-auto flex max-w-7xl items-center justify-between px-6 py-4 md:px-10 lg:px-12">
        <Link
          href="/"
          className="group flex items-center gap-2 font-display text-2xl font-bold tracking-tight text-shell transition-transform active:scale-95"
        >
          <div className="flex h-8 w-8 items-center justify-center rounded-lg bg-gradient-to-br from-ember-300 to-ember-500 shadow-[0_0_15px_rgba(251,191,36,0.3)] transition-shadow group-hover:shadow-[0_0_20px_rgba(251,191,36,0.5)]">
            <span className="text-slate-950 font-black text-lg">M</span>
          </div>
          <span>Meeting Flow</span>
        </Link>

        <nav className="hidden items-center gap-1 text-sm md:flex">
          {navItems.map((item) => {
            const active = isActive(item.href);
            return (
              <Link
                key={item.href}
                href={item.href}
                className={cn(
                  "relative rounded-full px-4 py-2 text-sm font-medium transition-all duration-200",
                  active
                    ? "bg-white/12 text-white font-semibold"
                    : "text-slate-400 hover:bg-white/8 hover:text-white"
                )}
              >
                {active && (
                  <motion.div
                    layoutId="nav-active-pill"
                    className="absolute inset-0 rounded-full bg-white/10"
                    transition={{ type: "spring", stiffness: 350, damping: 30 }}
                  />
                )}
                <span className="relative">{item.name}</span>
              </Link>
            );
          })}
        </nav>

        <div className="flex items-center gap-4">
          {!isAuthenticated && primaryDownloadHref ? (
            <Link
              href={primaryDownloadHref}
              target={isExternalDownload ? "_blank" : undefined}
              rel={isExternalDownload ? "noreferrer" : undefined}
              className="hidden rounded-full border border-ember-200/30 bg-ember-200/10 px-4 py-2 text-xs font-semibold uppercase tracking-[0.14em] text-ember-100 transition-colors hover:bg-ember-200/20 lg:inline-flex"
            >
              Download
            </Link>
          ) : null}
          <AuthButton isAuthenticated={isAuthenticated} />
        </div>
      </div>
    </motion.header>
  );
}
