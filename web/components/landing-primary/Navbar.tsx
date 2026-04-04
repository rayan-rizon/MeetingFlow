"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import { usePathname } from "next/navigation";
import { AnimatePresence, motion, useScroll, useMotionValueEvent } from "framer-motion";
import { Menu, X, Zap } from "lucide-react";
import { appConfig } from "@/lib/config";

const BRAND = "#f6a50d";

const links = [
  { label: "Features", href: "/#features" },
  { label: "How It Works", href: "/#how-it-works" },
  { label: "Use Cases", href: "/#use-cases" },
  { label: "Pricing", href: "/#pricing" },
  { label: "Privacy", href: "/#privacy" },
];

export function Navbar() {
  const [scrolled, setScrolled] = useState(false);
  const [hidden, setHidden] = useState(false);
  const [mobileOpen, setMobileOpen] = useState(false);
  const [currentHash, setCurrentHash] = useState("");
  const [hoveredLink, setHoveredLink] = useState<string | null>(null);
  const pathname = usePathname();
  const { scrollY } = useScroll();

  // Hide navbar on scroll down, show on scroll up
  useMotionValueEvent(scrollY, "change", (latest) => {
    const previous = scrollY.getPrevious() ?? 0;
    if (latest > previous && latest > 150) {
      setHidden(true);
    } else {
      setHidden(false);
    }
  });

  useEffect(() => {
    const onScroll = () => setScrolled(window.scrollY > 24);
    window.addEventListener("scroll", onScroll, { passive: true });
    return () => window.removeEventListener("scroll", onScroll);
  }, []);

  useEffect(() => {
    if (typeof window === "undefined") return;

    const syncHash = () => {
      setCurrentHash(window.location.hash);
    };

    syncHash();
    window.addEventListener("hashchange", syncHash);

    return () => {
      window.removeEventListener("hashchange", syncHash);
    };
  }, []);

  const isLinkActive = (href: string): boolean => {
    if (href === "/") {
      return currentHash === "";
    }
    const hash = href.split("#")[1];
    return currentHash === `#${hash}`;
  };

  const primaryDownloadHref =
    appConfig.downloads.mac !== "#"
      ? appConfig.downloads.mac
      : appConfig.downloads.windows !== "#"
        ? appConfig.downloads.windows
        : "/dashboard";

  const isExternalDownload = primaryDownloadHref.startsWith("http");
  const utilityLink =
    pathname === "/sign-in" || pathname === "/auth"
      ? { href: "/", label: "Back Home" }
      : { href: "/sign-in", label: "Sign In" };

  return (
    <motion.nav
      initial={{ y: -72, opacity: 0 }}
      animate={{ 
        y: hidden ? -72 : 0, 
        opacity: hidden ? 0 : 1 
      }}
      transition={{ duration: 0.35, ease: [0.22, 1, 0.36, 1] }}
      className="fixed top-0 left-0 right-0 z-50 transition-all duration-300"
      style={{
        background: scrolled
          ? "rgba(8,8,8,0.85)"
          : "rgba(8,8,8,0.4)",
        backdropFilter: "blur(24px) saturate(180%)",
        borderBottom: scrolled ? "1px solid rgba(245,164,13,0.15)" : "1px solid rgba(255,255,255,0.05)",
      }}
    >
      <div className="max-w-7xl mx-auto px-6 py-4 flex items-center justify-between">

        {/* Logo */}
        <Link href="/" className="flex items-center gap-2.5 group">
          <div
            className="w-8 h-8 rounded-xl flex items-center justify-center transition-all duration-300 group-hover:scale-110"
            style={{
              background: `linear-gradient(135deg, ${BRAND}, #d97706)`,
              boxShadow: `0 4px 16px ${BRAND}40`,
            }}
          >
            <Zap size={15} className="text-black fill-black" />
          </div>
          <span className="text-white font-bold" style={{ fontSize: "1.15rem" }}>
            Meeting<span style={{ color: BRAND }}>Flow</span>
          </span>
        </Link>

        {/* Desktop links */}
        <div className="hidden md:flex items-center gap-2">
          {links.map((link) => {
            const active = isLinkActive(link.href);
            const isHovered = hoveredLink === link.label;
            return (
              <a
                key={link.label}
                href={link.href}
                onMouseEnter={() => setHoveredLink(link.label)}
                onMouseLeave={() => setHoveredLink(null)}
                className={`relative px-5 py-2.5 rounded-full font-medium transition-colors duration-200 group overflow-hidden ${
                  active
                    ? "text-white"
                    : "text-[#9ca3af] hover:text-white"
                }`}
                style={{ fontSize: "0.95rem" }}
              >
                {/* Smooth background transition */}
                {(active || isHovered) && (
                  <span
                    className="absolute inset-0 rounded-full border border-white/[0.1] bg-white/[0.04]"
                    style={{
                      opacity: active ? 0.08 : 0.04,
                      transition: "opacity 200ms ease-out",
                    }}
                  />
                )}
                
                {/* Smooth glowing underline */}
                {(active || isHovered) && (
                  <span
                    className="absolute bottom-1.5 left-1/2 -translate-x-1/2 h-[2px] rounded-full"
                    style={{
                      width: "33%",
                      background: `linear-gradient(90deg, transparent, ${BRAND}, transparent)`,
                      boxShadow: `0 0 8px ${BRAND}cc, 0 0 16px ${BRAND}88, 0 0 24px ${BRAND}44`,
                      opacity: active ? 1 : 0.6,
                      transition: "opacity 200ms ease-out",
                    }}
                  />
                )}
                
                <span className="relative z-10">{link.label}</span>
              </a>
            );
          })}
        </div>

        {/* Desktop CTAs */}
        <div className="hidden md:flex items-center gap-3">
          <Link
            href={utilityLink.href}
            className="inline-flex h-10 items-center rounded-full border border-[#f6a50d]/25 bg-white/[0.04] px-5 text-sm font-semibold tracking-wide text-white/75 transition-all duration-200 hover:border-[#f6a50d]/40 hover:bg-white/[0.08] hover:text-white"
          >
            {utilityLink.label}
          </Link>
          <a
            href={primaryDownloadHref}
            target={isExternalDownload ? "_blank" : undefined}
            rel={isExternalDownload ? "noreferrer" : undefined}
            className="inline-flex h-10 items-center rounded-full px-6 text-sm font-bold tracking-wide text-[#1a0f00] transition-all duration-200 hover:scale-[1.03] hover:shadow-xl active:scale-[0.97]"
            style={{
              background: `linear-gradient(135deg, ${BRAND}, #d97706)`,
              boxShadow: `0 4px 18px ${BRAND}38`,
            }}
          >
            Download Free
          </a>
        </div>

        {/* Mobile toggle */}
        <button
          className="md:hidden text-white/80 hover:text-white transition-colors p-1"
          onClick={() => setMobileOpen(!mobileOpen)}
          aria-label={mobileOpen ? "Close menu" : "Open menu"}
        >
          {mobileOpen ? <X size={22} /> : <Menu size={22} />}
        </button>
      </div>

      {/* Mobile menu */}
      <AnimatePresence>
        {mobileOpen && (
          <motion.div
            initial={{ opacity: 0, height: 0 }}
            animate={{ opacity: 1, height: "auto" }}
            exit={{ opacity: 0, height: 0 }}
            transition={{ duration: 0.25, ease: "easeInOut" }}
            className="md:hidden overflow-hidden border-t border-white/[0.06]"
            style={{ background: "rgba(10,10,10,0.96)", backdropFilter: "blur(24px)" }}
          >
            <div className="px-6 py-5 flex flex-col gap-4">
              {links.map((link) => (
                <a
                  key={link.label}
                  href={link.href}
                  className="text-[#9ca3af] hover:text-white transition-colors py-1 font-medium"
                  onClick={() => setMobileOpen(false)}
                  style={{ fontSize: "0.95rem" }}
                >
                  {link.label}
                </a>
              ))}
              <div className="h-px bg-white/[0.06] my-1" />
              <Link
                href={utilityLink.href}
                onClick={() => setMobileOpen(false)}
                className="inline-flex h-11 w-full items-center justify-center rounded-full border border-white/12 bg-white/[0.04] px-5 text-sm font-semibold tracking-wide text-white/80 transition-all hover:bg-white/[0.08]"
              >
                {utilityLink.label}
              </Link>
              <a
                href={primaryDownloadHref}
                target={isExternalDownload ? "_blank" : undefined}
                rel={isExternalDownload ? "noreferrer" : undefined}
                onClick={() => setMobileOpen(false)}
                className="inline-flex h-11 w-full items-center justify-center rounded-full text-sm font-bold tracking-wide text-black transition-all hover:scale-[1.02]"
                style={{ background: `linear-gradient(135deg, ${BRAND}, #d97706)` }}
              >
                Download Free
              </a>
            </div>
          </motion.div>
        )}
      </AnimatePresence>
    </motion.nav>
  );
}
