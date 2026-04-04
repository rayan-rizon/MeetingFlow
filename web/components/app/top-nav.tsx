"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useEffect, useState, useCallback } from "react";
import { motion, AnimatePresence } from "framer-motion";
import { AuthButton } from "@/components/app/auth-button";
import { cn } from "@/lib/utils";
import { appConfig } from "@/lib/config";
import { Menu, X, ChevronRight } from "lucide-react";

export function TopNav({
  isAuthenticated
}: {
  isAuthenticated: boolean;
}) {
  const pathname = usePathname();
  const [currentHash, setCurrentHash] = useState("");
  const [hoveredItem, setHoveredItem] = useState<string | null>(null);
  const [mobileOpen, setMobileOpen] = useState(false);
  const [isScrolled, setIsScrolled] = useState(false);
  const isAppRoute = pathname.startsWith("/dashboard");

  // Marketing navigation - always available
  const marketingNavItems = [
    { name: "Overview", href: "/" },
    { name: "Features", href: "/#features", scrollTo: "features" },
    { name: "Pricing", href: "/pricing" },
    { name: "Privacy", href: "/#privacy", scrollTo: "privacy" },
  ];

  // Dashboard navigation - only for authenticated users
  const dashboardNavItems = [
    { name: "Dashboard", href: "/dashboard" },
    { name: "Account", href: "/dashboard/profile" },
    { name: "Billing", href: "/dashboard/billing" },
  ];

  // Combine nav items based on auth state and current route
  const getNavItems = useCallback(() => {
    if (isAuthenticated) {
      // When authenticated, show dashboard nav on app routes
      // On marketing pages, show marketing nav BUT with Dashboard as first item
      if (isAppRoute) {
        return dashboardNavItems;
      }
      return [{ name: "Dashboard", href: "/dashboard" }, ...marketingNavItems.slice(1)];
    }
    // Not authenticated - always show marketing nav
    return marketingNavItems;
  }, [isAuthenticated, isAppRoute]);

  const navItems = getNavItems();

  const primaryDownloadHref =
    appConfig.downloads.mac !== "#"
      ? appConfig.downloads.mac
      : appConfig.downloads.windows !== "#"
        ? appConfig.downloads.windows
        : null;

  const isExternalDownload = Boolean(primaryDownloadHref?.startsWith("http"));

  useEffect(() => {
    if (typeof window === "undefined") return;

    const syncHash = () => setCurrentHash(window.location.hash);
    const handleScroll = () => setIsScrolled(window.scrollY > 20);

    syncHash();
    handleScroll();
    
    window.addEventListener("hashchange", syncHash);
    window.addEventListener("scroll", handleScroll, { passive: true });

    return () => {
      window.removeEventListener("hashchange", syncHash);
      window.removeEventListener("scroll", handleScroll);
    };
  }, [pathname]);

  // Close mobile menu on route change
  useEffect(() => {
    setMobileOpen(false);
  }, [pathname]);

  if (pathname === "/auth" || pathname === "/reset-password") {
    return null;
  }

  function isActive(href: string): boolean {
    if (href.includes("#")) {
      const [targetPath, targetHash] = href.split("#");
      const normalizedPath = targetPath || "/";
      return pathname === normalizedPath && currentHash === `#${targetHash}`;
    }

    if (href === "/") {
      return pathname === "/" && currentHash === "";
    }

    if (href === "/dashboard") return pathname === "/dashboard";
    return pathname === href || pathname.startsWith(href + "/");
  }

  // Handle navigation click for smooth hash scrolling
  const handleNavClick = (e: React.MouseEvent<HTMLAnchorElement>, item: { href: string; scrollTo?: string }) => {
    if (item.scrollTo) {
      e.preventDefault();
      
      // Update hash immediately for active state
      window.history.pushState(null, "", item.href);
      setCurrentHash(`#${item.scrollTo}`);
      
      // Scroll to section smoothly
      const element = document.getElementById(item.scrollTo);
      if (element) {
        const navHeight = 72; // Header height
        const elementPosition = element.getBoundingClientRect().top + window.scrollY - navHeight - 20;
        window.scrollTo({
          top: elementPosition,
          behavior: "smooth"
        });
      }
    }
  };

  return (
    <>
      <motion.header
        initial={{ y: -100, opacity: 0 }}
        animate={{ y: 0, opacity: 1 }}
        transition={{ duration: 0.5, ease: [0.22, 1, 0.36, 1] }}
        className={cn(
          "fixed top-0 left-0 right-0 z-50 transition-all duration-300",
          isScrolled 
            ? "border-b border-white/10 bg-black/80 shadow-xl backdrop-blur-xl" 
            : "border-b border-transparent bg-transparent"
        )}
      >
        <div className="mx-auto flex max-w-7xl items-center justify-between px-6 py-4 md:px-10 lg:px-12">
          {/* Logo */}
          <Link
            href={isAuthenticated ? "/dashboard" : "/"}
            className="group flex items-center gap-2 font-display text-2xl font-bold tracking-tight text-white transition-transform active:scale-95"
          >
            <div className="flex h-8 w-8 items-center justify-center rounded-lg bg-gradient-to-br from-amber-400 to-ember-500 shadow-[0_0_15px_rgba(251,191,36,0.3)] transition-shadow group-hover:shadow-[0_0_20px_rgba(251,191,36,0.5)]">
              <span className="text-slate-950 font-black text-lg">M</span>
            </div>
            <span className="hidden sm:inline">Meeting Flow</span>
          </Link>

          {/* Desktop Navigation */}
          <nav className="hidden items-center gap-1 text-sm md:flex">
            {navItems.map((item) => {
              const active = isActive(item.href);
              const isHovered = hoveredItem === item.href;
              
              return (
                <Link
                  key={item.href}
                  href={item.href}
                  onClick={(e) => handleNavClick(e, item)}
                  onMouseEnter={() => setHoveredItem(item.href)}
                  onMouseLeave={() => setHoveredItem(null)}
                  className={cn(
                    "relative rounded-full px-4 py-2 text-sm font-medium transition-all duration-200",
                    active
                      ? "text-white font-semibold"
                      : "text-slate-400 hover:text-white"
                  )}
                >
                  {/* Active background */}
                  <motion.div
                    className="absolute inset-0 rounded-full bg-white/10"
                    initial={false}
                    animate={{ opacity: active ? 1 : 0 }}
                    transition={{ duration: 0.2 }}
                  />
                  
                  {/* Hover/Active underline indicator */}
                  <motion.div
                    className="absolute bottom-0 left-1/2 h-[2px] rounded-full"
                    initial={false}
                    animate={{ 
                      width: active || isHovered ? "50%" : "0%",
                      x: "-50%",
                      opacity: active ? 1 : 0.6
                    }}
                    transition={{ duration: 0.2, ease: "easeOut" }}
                    style={{
                      background: "linear-gradient(90deg, transparent, #fbbf24, transparent)",
                      boxShadow: "0 0 8px rgba(251, 191, 36, 0.8)",
                    }}
                  />
                  
                  <span className="relative z-10">{item.name}</span>
                </Link>
              );
            })}
          </nav>

          {/* Right side actions */}
          <div className="flex items-center gap-3">
            {!isAuthenticated && primaryDownloadHref && (
              <Link
                href={primaryDownloadHref}
                target={isExternalDownload ? "_blank" : undefined}
                rel={isExternalDownload ? "noreferrer" : undefined}
                className="hidden rounded-full border border-amber-400/30 bg-amber-400/10 px-4 py-2 text-xs font-semibold uppercase tracking-[0.14em] text-amber-100 transition-all hover:bg-amber-400/20 lg:inline-flex"
              >
                Download
              </Link>
            )}
            
            <div className="hidden md:block">
              <AuthButton isAuthenticated={isAuthenticated} />
            </div>

            {/* Mobile menu button */}
            <button
              onClick={() => setMobileOpen(!mobileOpen)}
              className="md:hidden flex h-10 w-10 items-center justify-center rounded-full border border-white/10 bg-white/5 text-white transition-colors hover:bg-white/10"
              aria-label={mobileOpen ? "Close menu" : "Open menu"}
            >
              <AnimatePresence mode="wait">
                {mobileOpen ? (
                  <motion.div
                    key="close"
                    initial={{ rotate: -90, opacity: 0 }}
                    animate={{ rotate: 0, opacity: 1 }}
                    exit={{ rotate: 90, opacity: 0 }}
                    transition={{ duration: 0.15 }}
                  >
                    <X className="h-5 w-5" />
                  </motion.div>
                ) : (
                  <motion.div
                    key="menu"
                    initial={{ rotate: 90, opacity: 0 }}
                    animate={{ rotate: 0, opacity: 1 }}
                    exit={{ rotate: -90, opacity: 0 }}
                    transition={{ duration: 0.15 }}
                  >
                    <Menu className="h-5 w-5" />
                  </motion.div>
                )}
              </AnimatePresence>
            </button>
          </div>
        </div>
      </motion.header>

      {/* Mobile Menu */}
      <AnimatePresence>
        {mobileOpen && (
          <motion.div
            initial={{ opacity: 0, y: -20 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: -20 }}
            transition={{ duration: 0.2, ease: "easeOut" }}
            className="fixed top-[72px] left-0 right-0 z-40 md:hidden"
          >
            <div className="mx-4 rounded-2xl border border-white/10 bg-black/95 backdrop-blur-xl shadow-2xl overflow-hidden">
              <nav className="p-4 space-y-1">
                {navItems.map((item, index) => {
                  const active = isActive(item.href);
                  return (
                    <motion.div
                      key={item.href}
                      initial={{ opacity: 0, x: -20 }}
                      animate={{ opacity: 1, x: 0 }}
                      transition={{ delay: index * 0.05 }}
                    >
                      <Link
                        href={item.href}
                        onClick={(e) => {
                          handleNavClick(e, item);
                          setMobileOpen(false);
                        }}
                        className={cn(
                          "flex items-center justify-between rounded-xl px-4 py-3 text-sm font-medium transition-colors",
                          active
                            ? "bg-white/10 text-white"
                            : "text-slate-400 hover:bg-white/5 hover:text-white"
                        )}
                      >
                        <span>{item.name}</span>
                        <ChevronRight className={cn(
                          "h-4 w-4 transition-transform",
                          active ? "text-amber-400" : "text-slate-500"
                        )} />
                      </Link>
                    </motion.div>
                  );
                })}
              </nav>
              
              <div className="border-t border-white/10 p-4">
                <div className="flex items-center justify-between">
                  {!isAuthenticated && primaryDownloadHref && (
                    <Link
                      href={primaryDownloadHref}
                      target={isExternalDownload ? "_blank" : undefined}
                      rel={isExternalDownload ? "noreferrer" : undefined}
                      className="rounded-full border border-amber-400/30 bg-amber-400/10 px-4 py-2 text-xs font-semibold uppercase tracking-[0.14em] text-amber-100 transition-all hover:bg-amber-400/20"
                    >
                      Download
                    </Link>
                  )}
                  <div className="ml-auto">
                    <AuthButton isAuthenticated={isAuthenticated} />
                  </div>
                </div>
              </div>
            </div>
          </motion.div>
        )}
      </AnimatePresence>

      {/* Spacer for fixed header */}
      <div className="h-[72px]" />
    </>
  );
}
