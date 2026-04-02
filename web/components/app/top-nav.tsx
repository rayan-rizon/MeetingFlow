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
    { name: "Setup", href: "/app/setup" },
    { name: "Billing", href: "/app/billing" }
  ];

  const marketingNavItems = [
    { name: "Product", href: "/" },
    { name: "Features", href: "/#features" },
    { name: "Pricing", href: "/#pricing" },
    { name: "Privacy", href: "/#privacy" }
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

  return (
    <motion.header 
      initial={{ y: -20, opacity: 0 }}
      animate={{ y: 0, opacity: 1 }}
      className="sticky top-0 z-50 border-b border-white/10 bg-black/55 shadow-xl backdrop-blur-xl"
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
            const normalizedHref = item.href.split("#")[0] || "/";
            const isRootAnchor = item.href.startsWith("/#");
            const isActive = !isRootAnchor && pathname === normalizedHref;
            return (
              <Link 
                key={item.href}
                href={item.href} 
                className={cn(
                  "relative rounded-full px-4 py-2 transition-all duration-300",
                  isActive 
                    ? "bg-white/10 text-ember-200"
                    : "text-slate-300 hover:bg-white/10 hover:text-white"
                )}
              >
                {item.name}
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
