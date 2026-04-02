"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import { usePathname } from "next/navigation";
import { AnimatePresence, motion } from "framer-motion";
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
  const [mobileOpen, setMobileOpen] = useState(false);
  const pathname = usePathname();

  useEffect(() => {
    const onScroll = () => setScrolled(window.scrollY > 24);
    window.addEventListener("scroll", onScroll, { passive: true });
    return () => window.removeEventListener("scroll", onScroll);
  }, []);

  const primaryDownloadHref =
    appConfig.downloads.mac !== "#"
      ? appConfig.downloads.mac
      : appConfig.downloads.windows !== "#"
        ? appConfig.downloads.windows
        : "/app";

  const isExternalDownload = primaryDownloadHref.startsWith("http");
  const utilityLink =
    pathname === "/sign-in" || pathname === "/auth"
      ? { href: "/", label: "Back Home" }
      : { href: "/sign-in", label: "Sign In" };

  return (
    <motion.nav
      initial={{ y: -72, opacity: 0 }}
      animate={{ y: 0, opacity: 1 }}
      transition={{ duration: 0.55, ease: [0.22, 1, 0.36, 1] }}
      className="fixed top-0 left-0 right-0 z-50 transition-all duration-300"
      style={{
        background: scrolled
          ? "rgba(8,8,8,0.88)"
          : "transparent",
        backdropFilter: scrolled ? "blur(20px) saturate(180%)" : "none",
        borderBottom: scrolled ? "1px solid rgba(245,164,13,0.12)" : "1px solid transparent",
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
          <span className="text-white font-bold" style={{ fontSize: "var(--title-large)" }}>
            Meeting<span style={{ color: BRAND }}>Flow</span>
          </span>
        </Link>

        {/* Desktop links */}
        <div className="hidden md:flex items-center gap-7">
          {links.map((link) => (
            <a
              key={link.label}
              href={link.href}
              className="relative text-[#7a7f8c] font-medium transition-colors duration-200 hover:text-white group"
              style={{ fontSize: "var(--body-medium)" }}
            >
              {link.label}
              <span
                className="absolute -bottom-0.5 left-0 right-0 h-px scale-x-0 group-hover:scale-x-100 transition-transform duration-300 origin-left"
                style={{ background: BRAND }}
              />
            </a>
          ))}
        </div>

        {/* Desktop CTAs */}
        <div className="hidden md:flex items-center gap-3">
          <Link
            href={utilityLink.href}
            className="inline-flex h-10 items-center rounded-full border border-white/12 bg-white/[0.04] px-5 text-xs font-semibold tracking-wide text-white/75 transition-all duration-200 hover:border-white/20 hover:bg-white/[0.08] hover:text-white"
          >
            {utilityLink.label}
          </Link>
          <a
            href={primaryDownloadHref}
            target={isExternalDownload ? "_blank" : undefined}
            rel={isExternalDownload ? "noreferrer" : undefined}
            className="inline-flex h-10 items-center rounded-full px-6 text-xs font-bold tracking-wide text-black transition-all duration-200 hover:scale-[1.03] hover:shadow-xl active:scale-[0.97]"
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
                  style={{ fontSize: "var(--body-medium)" }}
                >
                  {link.label}
                </a>
              ))}
              <div className="h-px bg-white/[0.06] my-1" />
              <Link
                href={utilityLink.href}
                onClick={() => setMobileOpen(false)}
                className="inline-flex h-11 w-full items-center justify-center rounded-full border border-white/12 bg-white/[0.04] px-5 text-xs font-semibold tracking-wide text-white/80 transition-all hover:bg-white/[0.08]"
              >
                {utilityLink.label}
              </Link>
              <a
                href={primaryDownloadHref}
                target={isExternalDownload ? "_blank" : undefined}
                rel={isExternalDownload ? "noreferrer" : undefined}
                onClick={() => setMobileOpen(false)}
                className="inline-flex h-11 w-full items-center justify-center rounded-full text-xs font-bold tracking-wide text-black transition-all hover:scale-[1.02]"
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
