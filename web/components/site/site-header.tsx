"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useEffect, useRef, useState } from "react";
import { AnimatePresence, motion } from "framer-motion";
import { ArrowRight, Download, LayoutDashboard, Menu, X } from "lucide-react";
import { BrandLogo } from "@/components/brand-logo";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import type { DownloadCta } from "@/lib/downloads";
import { cn } from "@/lib/utils";

type NavItem = { name: string; href: string };

const navItems: NavItem[] = [
  { name: "How it works", href: "/#how-it-works" },
  { name: "Features", href: "/#features" },
  { name: "Use cases", href: "/#use-cases" },
  { name: "Pricing", href: "/pricing" },
  { name: "Download", href: "/download" },
];

/** The visitor's own platform mark, so nobody has to match an icon to their OS. */
function PlatformMark({
  platform,
  size = 15,
}: {
  platform: DownloadCta["platform"];
  size?: number;
}) {
  if (platform === "mac") return <AppleIcon size={size} />;
  if (platform === "windows") return <WindowsIcon size={size} />;
  return <Download style={{ width: size, height: size }} />;
}

/**
 * The header's primary action, resolved for one visitor rather than showing
 * every platform at once. A Windows visitor gets an honest disabled state
 * instead of a button that pretends a build exists.
 */
function HeaderCta({ cta, size }: { cta: DownloadCta; size: "sm" | "lg" }) {
  const lg = size === "lg";

  if (!cta.available) {
    return (
      <span
        className={cn(
          "inline-flex cursor-default items-center justify-center gap-2 rounded-full border border-hairline bg-white/[0.03] font-semibold text-ink-tertiary",
          lg ? "h-12 w-full text-sm" : "h-10 px-4 text-[13px]",
        )}
      >
        <PlatformMark platform={cta.platform} size={lg ? 17 : 15} />
        {cta.label}
      </span>
    );
  }

  const external = cta.href.startsWith("http");

  return (
    <Link
      href={cta.href}
      {...(external ? { target: "_blank", rel: "noreferrer" } : {})}
      className={cn(
        "group inline-flex items-center justify-center gap-2 rounded-full bg-brand-400 font-bold text-brand-fg transition-all duration-300 hover:bg-brand-300 hover:shadow-glow-brand active:scale-[0.98]",
        lg ? "h-12 w-full text-sm" : "h-10 px-4 text-[13px]",
      )}
    >
      <PlatformMark platform={cta.platform} size={lg ? 17 : 15} />
      {cta.label}
      <ArrowRight className="size-3.5 transition-transform duration-300 group-hover:translate-x-0.5" />
    </Link>
  );
}

export function SiteHeader({
  isAuthenticated,
  cta,
}: {
  isAuthenticated: boolean;
  cta: DownloadCta;
}) {
  const pathname = usePathname();
  const [scrolled, setScrolled] = useState(false);
  const [mobileOpen, setMobileOpen] = useState(false);
  const [observedSection, setObservedSection] = useState("");
  const progressRef = useRef<HTMLSpanElement>(null);

  // Anchors only exist on the home page, so scroll-spy state is scoped to it
  // by derivation rather than by resetting state from an effect.
  const activeSection = pathname === "/" ? observedSection : "";

  /**
   * One scroll listener drives two things: the header's material (transparent
   * over the hero, frosted once content passes beneath it) and the read
   * progress bar. The bar is written straight to the DOM as a transform rather
   * than through state — it changes every frame, and re-rendering the whole
   * header at 60fps to move a 2px line is not a trade worth making.
   */
  useEffect(() => {
    const onScroll = () => {
      const y = window.scrollY;
      setScrolled(y > 12);

      const track = document.documentElement.scrollHeight - window.innerHeight;
      const ratio = track > 0 ? Math.min(y / track, 1) : 0;
      if (progressRef.current) {
        progressRef.current.style.transform = `scaleX(${ratio})`;
      }
    };

    onScroll();
    window.addEventListener("scroll", onScroll, { passive: true });
    window.addEventListener("resize", onScroll, { passive: true });
    return () => {
      window.removeEventListener("scroll", onScroll);
      window.removeEventListener("resize", onScroll);
    };
  }, []);

  // Lock the page while the mobile sheet is open.
  useEffect(() => {
    document.body.style.overflow = mobileOpen ? "hidden" : "";
    return () => {
      document.body.style.overflow = "";
    };
  }, [mobileOpen]);

  /**
   * Scroll-spy for the in-page anchors. IntersectionObserver rather than a
   * scroll handler so it stays off the main thread, and `hashchange` alone
   * would never fire for ordinary scrolling.
   */
  useEffect(() => {
    if (pathname !== "/") return;

    const ids = navItems
      .filter((item) => item.href.startsWith("/#"))
      .map((item) => item.href.slice(2));

    const sections = ids
      .map((id) => document.getElementById(id))
      .filter((el): el is HTMLElement => Boolean(el));

    if (sections.length === 0) return;

    // Track the full intersecting set rather than reacting to each callback:
    // scrolling back above the first section must clear the highlight, not
    // leave the last-seen link stuck on.
    const intersecting = new Map<string, number>();

    const observer = new IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          if (entry.isIntersecting) {
            intersecting.set(entry.target.id, entry.intersectionRatio);
          } else {
            intersecting.delete(entry.target.id);
          }
        }

        const best = [...intersecting.entries()].sort((a, b) => b[1] - a[1])[0];
        setObservedSection(best?.[0] ?? "");
      },
      { rootMargin: "-45% 0px -45% 0px", threshold: [0, 0.25, 0.5, 1] },
    );

    sections.forEach((section) => observer.observe(section));
    return () => observer.disconnect();
  }, [pathname]);

  function isActive(href: string) {
    if (href.startsWith("/#")) {
      return pathname === "/" && activeSection === href.slice(2);
    }
    return pathname === href || pathname.startsWith(`${href}/`);
  }

  return (
    <>
      <header className="fixed inset-x-0 top-0 z-50 px-4 pt-3 md:px-6">
        <div
          className={cn(
            "relative mx-auto flex h-(--nav-height) max-w-content items-center justify-between gap-3 overflow-hidden rounded-2xl px-3 transition-all duration-300 ease-out-quint md:px-4",
            scrolled
              ? "border border-hairline bg-surface-sunken/85 shadow-panel backdrop-blur-2xl"
              : "border border-transparent bg-transparent",
          )}
        >
          {/*
            Read progress. Only meaningful once the header has something behind
            it, so it fades in with the frosted material rather than sitting on
            the hero as an unexplained line.
          */}
          <span
            aria-hidden="true"
            className={cn(
              "pointer-events-none absolute inset-x-0 bottom-0 h-px transition-opacity duration-300",
              scrolled ? "opacity-100" : "opacity-0",
            )}
          >
            <span
              ref={progressRef}
              className="block h-full origin-left bg-gradient-to-r from-brand-500 via-brand-400 to-brand-200"
              style={{ transform: "scaleX(0)" }}
            />
          </span>

          <BrandLogo
            href="/"
            className="group flex min-w-0 shrink-0 items-center gap-2.5"
            iconClassName="size-8 shrink-0 transition-transform duration-300 group-hover:scale-105"
            textClassName="font-display text-[17px] font-bold tracking-tight text-ink"
          />

          <nav
            aria-label="Primary"
            className="hidden items-center gap-0.5 lg:flex"
          >
            {navItems.map((item) => {
              const active = isActive(item.href);
              return (
                <Link
                  key={item.href}
                  href={item.href}
                  onClick={() => setMobileOpen(false)}
                  aria-current={active ? "page" : undefined}
                  className={cn(
                    "relative rounded-full px-3.5 py-2 text-[13px] font-medium transition-colors duration-200",
                    active ? "text-ink" : "text-ink-secondary hover:text-ink",
                  )}
                >
                  {active ? (
                    <motion.span
                      layoutId="site-nav-pill"
                      className="absolute inset-0 rounded-full bg-white/[0.07]"
                      transition={{ type: "spring", stiffness: 380, damping: 32 }}
                    />
                  ) : null}
                  <span className="relative">{item.name}</span>
                </Link>
              );
            })}
          </nav>

          <div className="flex items-center gap-2">
            {isAuthenticated ? (
              <Link
                href="/dashboard"
                className="hidden h-10 items-center gap-2 rounded-full border border-hairline bg-white/[0.04] px-4 text-[13px] font-semibold text-ink transition-colors hover:bg-white/[0.08] sm:inline-flex"
              >
                <LayoutDashboard className="size-4" />
                Dashboard
              </Link>
            ) : (
              <Link
                href="/sign-in"
                className="hidden h-10 items-center rounded-full px-3.5 text-[13px] font-semibold text-ink-secondary transition-colors hover:text-ink sm:inline-flex"
              >
                Sign in
              </Link>
            )}

            <span className="hidden sm:inline-flex">
              <HeaderCta cta={cta} size="sm" />
            </span>

            <button
              type="button"
              onClick={() => setMobileOpen((open) => !open)}
              aria-expanded={mobileOpen}
              aria-controls="site-mobile-nav"
              aria-label={mobileOpen ? "Close menu" : "Open menu"}
              className="flex size-10 items-center justify-center rounded-full border border-hairline bg-white/[0.05] text-ink transition-colors hover:bg-white/[0.1] lg:hidden"
            >
              {mobileOpen ? (
                <X className="size-[18px]" />
              ) : (
                <Menu className="size-[18px]" />
              )}
            </button>
          </div>
        </div>
      </header>

      <AnimatePresence>
        {mobileOpen ? (
          <motion.div
            id="site-mobile-nav"
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            transition={{ duration: 0.18 }}
            className="fixed inset-0 z-40 bg-surface-sunken/95 backdrop-blur-xl lg:hidden"
          >
            <nav
              aria-label="Mobile"
              className="mx-auto flex h-full max-w-content flex-col gap-1 overflow-y-auto px-6 pt-[calc(var(--nav-height)+2rem)] pb-10"
            >
              {navItems.map((item, i) => (
                <motion.div
                  key={item.href}
                  initial={{ opacity: 0, y: 12 }}
                  animate={{ opacity: 1, y: 0 }}
                  transition={{ delay: 0.04 * i, duration: 0.3 }}
                >
                  <Link
                    href={item.href}
                    onClick={() => setMobileOpen(false)}
                    className="flex items-center justify-between border-b border-hairline-subtle py-4 font-display text-xl font-semibold text-ink"
                  >
                    {item.name}
                    <span className="font-mono text-xs text-ink-faint">
                      {String(i + 1).padStart(2, "0")}
                    </span>
                  </Link>
                </motion.div>
              ))}

              <div className="mt-8 grid gap-3">
                <HeaderCta cta={cta} size="lg" />
                {cta.detail ? (
                  <p className="text-center text-xs text-ink-tertiary">
                    {cta.detail}
                  </p>
                ) : null}
                <Link
                  href={isAuthenticated ? "/dashboard" : "/sign-in"}
                  className="flex h-12 items-center justify-center rounded-full border border-hairline bg-white/[0.04] text-sm font-semibold text-ink"
                >
                  {isAuthenticated ? "Open dashboard" : "Sign in"}
                </Link>
              </div>
            </nav>
          </motion.div>
        ) : null}
      </AnimatePresence>
    </>
  );
}
