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
import { useSmoothScroll } from "@/components/providers/smooth-scroll-provider";

type NavItem = { name: string; href: string };

const navItems: NavItem[] = [
  { name: "How it works", href: "/#how-it-works" },
  { name: "Features", href: "/#features" },
  // The comparison is the page's strongest argument, so it gets a nav slot of
  // its own rather than living only behind a scroll.
  { name: "Compare", href: "/#compare" },
  { name: "Pricing", href: "/pricing" },
  { name: "Download", href: "/download" },
];

/** The visitor's own platform mark, so nobody has to match an icon to their OS. */
function PlatformMark({
  platform,
  size = 12,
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
 * every platform at once.
 */
function HeaderCta({ cta, size }: { cta: DownloadCta; size: "sm" | "lg" }) {
  const lg = size === "lg";

  if (!cta.available) {
    return (
      <span
        className={cn(
          "inline-flex shrink-0 items-center justify-center gap-1.5 whitespace-nowrap rounded-full border border-hairline bg-white/[0.03] font-semibold text-ink-tertiary",
          lg ? "h-11 w-full text-sm" : "h-8 px-3.5 text-[12px]",
        )}
      >
        <PlatformMark platform={cta.platform} size={lg ? 15 : 13} />
        <span>{cta.label}</span>
      </span>
    );
  }

  const external = cta.href.startsWith("http");

  return (
    <Link
      href={cta.href}
      {...(external ? { target: "_blank", rel: "noreferrer" } : {})}
      className={cn(
        "group relative inline-flex shrink-0 items-center justify-center gap-1.5 overflow-hidden whitespace-nowrap rounded-full bg-gradient-to-b from-[#ff6b26] via-[#ff5500] to-[#e64700] font-semibold text-white shadow-[inset_0_1px_0_0_rgba(255,255,255,0.32),inset_0_-1px_0_0_rgba(0,0,0,0.22),0_2px_8px_-1px_rgba(0,0,0,0.4),0_4px_16px_-2px_rgba(255,85,0,0.32)] transition-all duration-200 hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-[inset_0_1px_0_0_rgba(255,255,255,0.42),0_4px_20px_-2px_rgba(255,85,0,0.45)] hover:scale-[1.02] active:scale-[0.96] active:from-[#e64700] active:to-[#c93b00] active:shadow-[inset_0_1.5px_2px_0_rgba(0,0,0,0.35)]",
        lg ? "h-11 w-full text-sm" : "h-8 px-3.5 text-[12px]",
      )}
    >
      {/* Subtle shine sweep on hover */}
      <span
        aria-hidden="true"
        className="pointer-events-none absolute inset-0 -translate-x-full rounded-full bg-gradient-to-r from-transparent via-white/25 to-transparent transition-transform duration-500 group-hover:translate-x-full"
      />
      <span className="relative -top-0.5 flex size-4 shrink-0 items-center justify-center drop-shadow-[0_1px_1px_rgba(0,0,0,0.25)]">
        <PlatformMark platform={cta.platform} size={lg ? 15 : 13} />
      </span>
      <span className="leading-none drop-shadow-[0_1px_1px_rgba(0,0,0,0.25)]">{cta.label}</span>
      <span className="flex size-4 shrink-0 items-center justify-center drop-shadow-[0_1px_1px_rgba(0,0,0,0.25)]">
        <ArrowRight className="size-3.5 transition-transform duration-200 group-hover:translate-x-0.5" />
      </span>
    </Link>
  );
}

function useScrollProgress(progressRef: React.RefObject<HTMLSpanElement | null>) {
  const [scrolled, setScrolled] = useState(false);

  useEffect(() => {
    if (typeof window === "undefined") return;

    let frame = 0;
    let extent = document.documentElement.scrollHeight - window.innerHeight;
    const update = () => {
      frame = 0;
      setScrolled(window.scrollY > 10);
      if (progressRef.current) {
        progressRef.current.style.transform = `scaleX(${extent > 0 ? Math.min(1, Math.max(0, window.scrollY / extent)) : 0})`;
      }
    };
    const schedule = () => {
      if (!frame) frame = window.requestAnimationFrame(update);
    };
    const measure = () => {
      extent = document.documentElement.scrollHeight - window.innerHeight;
      schedule();
    };
    window.addEventListener("scroll", schedule, { passive: true });
    window.addEventListener("resize", measure);
    const observer = new ResizeObserver(measure);
    observer.observe(document.body);
    update();
    return () => {
      window.removeEventListener("scroll", schedule);
      window.removeEventListener("resize", measure);
      observer.disconnect();
      window.cancelAnimationFrame(frame);
    };
  }, [progressRef]);

  return scrolled;
}

function useMobileMenuLock(
  mobileOpen: boolean,
  setMobileOpen: React.Dispatch<React.SetStateAction<boolean>>,
) {
  const { stop, start } = useSmoothScroll();

  // Lock body scroll and pause Lenis smooth scroll when mobile menu is open
  useEffect(() => {
    if (mobileOpen) {
      document.body.style.overflow = "hidden";
      stop();
    } else {
      document.body.style.overflow = "";
      start();
    }
    return () => {
      document.body.style.overflow = "";
      start();
    };
  }, [mobileOpen, start, stop]);

  // Close mobile menu on Escape key
  useEffect(() => {
    const handleKeyDown = (e: KeyboardEvent) => {
      if (e.key === "Escape" && mobileOpen) {
        setMobileOpen(false);
        document.querySelector<HTMLButtonElement>('[aria-controls="site-mobile-nav"]')?.focus();
      }
    };
    window.addEventListener("keydown", handleKeyDown);
    return () => window.removeEventListener("keydown", handleKeyDown);
  }, [mobileOpen, setMobileOpen]);

  // A hidden mobile drawer must not keep desktop scrolling locked after rotation.
  useEffect(() => {
    const desktop = window.matchMedia("(min-width: 1024px)");
    const closeOnDesktop = () => {
      if (desktop.matches) setMobileOpen(false);
    };
    desktop.addEventListener("change", closeOnDesktop);
    return () => desktop.removeEventListener("change", closeOnDesktop);
  }, [setMobileOpen]);
}

function useScrollSpy(pathname: string) {
  const [observedSection, setObservedSection] = useState("");

  // Scroll spy with IntersectionObserver (only on home page)
  useEffect(() => {
    if (pathname !== "/") return;

    const ids = navItems
      .filter((item) => item.href.startsWith("/#"))
      .map((item) => item.href.slice(2));

    const sections = ids
      .map((id) => document.getElementById(id))
      .filter((el): el is HTMLElement => Boolean(el));

    if (sections.length === 0) return;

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

  return pathname === "/" ? observedSection : "";
}

function useHeaderState(pathname: string) {
  const [mobileOpen, setMobileOpen] = useState(false);
  const progressRef = useRef<HTMLSpanElement>(null);

  const scrolled = useScrollProgress(progressRef);
  const activeSection = useScrollSpy(pathname);
  useMobileMenuLock(mobileOpen, setMobileOpen);

  const isActive = (href: string) => {
    if (href.startsWith("/#")) {
      return pathname === "/" && activeSection === href.slice(2);
    }
    return pathname === href || pathname.startsWith(`${href}/`);
  };

  return {
    scrolled,
    mobileOpen,
    setMobileOpen,
    progressRef,
    isActive,
  };
}

function DesktopNav({
  isActive,
  onItemClick,
}: {
  isActive: (href: string) => boolean;
  onItemClick: () => void;
}) {
  const pathname = usePathname();
  const { scrollTo } = useSmoothScroll();
  const [hoveredHref, setHoveredHref] = useState<string | null>(null);

  const handleNavClick = (
    e: React.MouseEvent<HTMLAnchorElement>,
    href: string,
  ) => {
    onItemClick();

    if (href.startsWith("/#") || href.startsWith("#")) {
      const hash = href.startsWith("/#") ? href.slice(1) : href;
      if (pathname === "/" || pathname === "") {
        e.preventDefault();
        const target = document.querySelector(hash) as HTMLElement | null;
        if (target) {
          scrollTo(target, { offset: -80, duration: 1.2 });
          window.history.pushState(null, "", hash);
        }
      }
    } else if (href === "/" && (pathname === "/" || pathname === "")) {
      e.preventDefault();
      scrollTo(0, { duration: 1.2 });
      window.history.pushState(null, "", "/");
    }
  };

  return (
    <nav
      aria-label="Primary"
      className="hidden items-center gap-0.5 lg:flex"
      onMouseLeave={() => setHoveredHref(null)}
    >
      {navItems.map((item) => {
        const active = isActive(item.href);
        const isHovered = hoveredHref === item.href;

        return (
          <Link
            key={item.href}
            href={item.href}
            onMouseEnter={() => setHoveredHref(item.href)}
            onClick={(e) => handleNavClick(e, item.href)}
            aria-current={active ? "page" : undefined}
            className={cn(
              "relative rounded-full px-3 py-1.5 text-[13px] font-medium transition-colors duration-150 whitespace-nowrap active:scale-[0.96]",
              active
                ? "text-ink font-semibold"
                : isHovered
                  ? "text-ink"
                  : "text-ink-secondary hover:text-ink",
            )}
          >
            {/* Sliding Hover Pill */}
            {isHovered ? (
              <motion.span
                layoutId="site-nav-hover-pill"
                className="absolute inset-0 rounded-full bg-white/[0.07] backdrop-blur-sm"
                transition={{ type: "spring", stiffness: 450, damping: 32 }}
              />
            ) : null}

            {/* Active Page Indicator */}
            {active && !isHovered ? (
              <motion.span
                layoutId="site-nav-active-pill"
                className="absolute inset-0 rounded-full border border-white/[0.06] bg-white/[0.035] shadow-[inset_0_1px_0_0_rgba(255,255,255,0.05)]"
                transition={{ type: "spring", stiffness: 450, damping: 32 }}
              />
            ) : null}

            <span className="relative z-10 flex items-center gap-1.5">
              {item.name}
              {active ? (
                <span className="size-1 rounded-full bg-gradient-to-r from-brand-300 to-brand-400 shadow-[0_0_5px_rgba(255,107,38,0.5)]" />
              ) : null}
            </span>
          </Link>
        );
      })}
    </nav>
  );
}

function HeaderActionButtons({
  isAuthenticated,
  cta,
  mobileOpen,
  onToggleMobile,
}: {
  isAuthenticated: boolean;
  cta: DownloadCta;
  mobileOpen: boolean;
  onToggleMobile: () => void;
}) {
  const pathname = usePathname();

  return (
    <div className="flex shrink-0 items-center gap-1.5 sm:gap-2">
      {isAuthenticated ? (
        <Link
          href="/dashboard"
          className="hidden h-8 shrink-0 items-center gap-1.5 whitespace-nowrap rounded-full border border-white/[0.06] bg-white/[0.03] px-3.5 text-[12px] font-semibold text-ink shadow-[inset_0_1px_0_0_rgba(255,255,255,0.04)] backdrop-blur-md transition-all duration-200 hover:border-white/[0.09] hover:bg-white/[0.07] active:scale-[0.96] sm:inline-flex"
        >
          <LayoutDashboard className="size-3.5 text-brand-300" />
          <span>Dashboard</span>
        </Link>
      ) : (
        <Link
          href="/sign-in"
          className={cn(
            "hidden h-8 shrink-0 items-center justify-center whitespace-nowrap rounded-full border px-3.5 text-[12.5px] font-medium backdrop-blur-md transition-all duration-200 active:scale-[0.96] sm:inline-flex",
            pathname === "/sign-in"
              ? "border-white/[0.09] bg-white/[0.07] text-white font-semibold shadow-[inset_0_1px_0_0_rgba(255,255,255,0.06)]"
              : "border-white/[0.05] bg-white/[0.025] text-ink-secondary shadow-[inset_0_1px_0_0_rgba(255,255,255,0.03)] hover:border-white/[0.08] hover:bg-white/[0.06] hover:text-white",
          )}
        >
          Sign in
        </Link>
      )}

      <span className="hidden shrink-0 sm:inline-flex">
        <HeaderCta cta={cta} size="sm" />
      </span>

      {/* Mobile menu toggle button */}
      <button
        type="button"
        onClick={onToggleMobile}
        aria-expanded={mobileOpen}
        aria-controls="site-mobile-nav"
        aria-label={mobileOpen ? "Close menu" : "Open menu"}
        className="flex size-11 shrink-0 items-center justify-center rounded-full border border-white/[0.06] bg-white/[0.03] text-ink shadow-[inset_0_1px_0_0_rgba(255,255,255,0.04)] backdrop-blur-md transition-all duration-200 hover:border-white/[0.09] hover:bg-white/[0.07] active:scale-[0.96] lg:hidden"
      >
        <AnimatePresence mode="wait" initial={false}>
          {mobileOpen ? (
            <motion.span
              key="close"
              initial={{ rotate: -90, opacity: 0 }}
              animate={{ rotate: 0, opacity: 1 }}
              exit={{ rotate: 90, opacity: 0 }}
              transition={{ duration: 0.15 }}
              className="flex items-center justify-center"
            >
              <X className="size-3.5" />
            </motion.span>
          ) : (
            <motion.span
              key="menu"
              initial={{ rotate: 90, opacity: 0 }}
              animate={{ rotate: 0, opacity: 1 }}
              exit={{ rotate: -90, opacity: 0 }}
              transition={{ duration: 0.15 }}
              className="flex items-center justify-center"
            >
              <Menu className="size-3.5" />
            </motion.span>
          )}
        </AnimatePresence>
      </button>
    </div>
  );
}

function MobileMenuDrawer({
  isOpen,
  onClose,
  isActive,
  isAuthenticated,
  cta,
}: {
  isOpen: boolean;
  onClose: () => void;
  isActive: (href: string) => boolean;
  isAuthenticated: boolean;
  cta: DownloadCta;
}) {
  const pathname = usePathname();
  const { scrollTo } = useSmoothScroll();

  const handleMobileNavClick = (
    e: React.MouseEvent<HTMLAnchorElement>,
    href: string,
  ) => {
    onClose();

    if (href.startsWith("/#") || href.startsWith("#")) {
      const hash = href.startsWith("/#") ? href.slice(1) : href;
      if (pathname === "/" || pathname === "") {
        e.preventDefault();
        const target = document.querySelector(hash) as HTMLElement | null;
        if (target) {
          setTimeout(() => {
            scrollTo(target, { offset: -80, duration: 1.2 });
            window.history.pushState(null, "", hash);
          }, 80);
        }
      }
    } else if (href === "/" && (pathname === "/" || pathname === "")) {
      e.preventDefault();
      setTimeout(() => {
        scrollTo(0, { duration: 1.2 });
        window.history.pushState(null, "", "/");
      }, 80);
    }
  };

  return (
    <AnimatePresence>
      {isOpen ? (
        <>
          {/* Backdrop */}
          <motion.div
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            transition={{ duration: 0.2 }}
            onClick={onClose}
            className="fixed inset-0 z-40 bg-black/60 backdrop-blur-sm lg:hidden pointer-events-auto"
          />

          {/* Floating Glass Dropdown Card */}
          <motion.div
            id="site-mobile-nav"
            initial={{ opacity: 0, y: -12, scale: 0.97 }}
            animate={{ opacity: 1, y: 0, scale: 1 }}
            exit={{ opacity: 0, y: -12, scale: 0.97 }}
            transition={{ type: "spring", stiffness: 420, damping: 32 }}
            data-lenis-prevent
            className="fixed inset-x-3 top-[calc(var(--nav-height)+env(safe-area-inset-top,0px)+0.75rem)] z-50 mx-auto max-w-sm max-h-[calc(100dvh-var(--nav-height)-env(safe-area-inset-top,0px)-1.5rem)] overflow-y-auto overscroll-contain rounded-3xl border border-white/[0.08] bg-[#08080a]/80 p-3.5 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.08),0_24px_60px_-12px_rgba(0,0,0,0.95)] backdrop-blur-2xl backdrop-saturate-150 lg:hidden pointer-events-auto"
          >
            <nav aria-label="Mobile" className="flex flex-col gap-1">
              {navItems.map((item, i) => {
                const active = isActive(item.href);

                return (
                  <motion.div
                    key={item.href}
                    initial={{ opacity: 0, x: -8 }}
                    animate={{ opacity: 1, x: 0 }}
                    transition={{ delay: 0.03 * i + 0.04, duration: 0.25 }}
                  >
                    <Link
                      href={item.href}
                      onClick={(e) => handleMobileNavClick(e, item.href)}
                      className={cn(
                        "group flex min-h-11 items-center justify-between rounded-xl px-3.5 py-2.5 text-[15px] font-medium transition-all duration-200 active:scale-[0.96]",
                        active
                          ? "bg-white/[0.08] text-ink font-semibold"
                          : "text-ink-secondary hover:bg-white/[0.05] hover:text-ink",
                      )}
                    >
                      <span className="flex items-center gap-2">
                        {active ? (
                          <span className="size-1.5 rounded-full bg-gradient-to-r from-brand-300 to-brand-400 shadow-[0_0_6px_rgba(255,107,38,0.5)]" />
                        ) : null}
                        {item.name}
                      </span>
                      <span className="font-mono text-[10px] text-ink-faint transition-colors group-hover:text-ink-tertiary">
                        {String(i + 1).padStart(2, "0")}
                      </span>
                    </Link>
                  </motion.div>
                );
              })}

              <div className="mt-2.5 flex flex-col gap-2 border-t border-hairline-subtle pt-2.5">
                <HeaderCta cta={cta} size="lg" />
                {cta.detail ? (
                  <p className="text-center text-[10.5px] text-ink-tertiary">
                    {cta.detail}
                  </p>
                ) : null}
                <Link
                  href={isAuthenticated ? "/dashboard" : "/sign-in"}
                  onClick={onClose}
                  className="flex h-11 items-center justify-center rounded-full border border-white/[0.06] bg-white/[0.025] text-sm font-medium text-ink-secondary shadow-[inset_0_1px_0_0_rgba(255,255,255,0.03)] transition-all duration-200 hover:border-white/[0.09] hover:bg-white/[0.06] hover:text-white active:scale-[0.96]"
                >
                  {isAuthenticated ? "Open dashboard" : "Sign in"}
                </Link>
              </div>
            </nav>
          </motion.div>
        </>
      ) : null}
    </AnimatePresence>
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
  const { scrollTo } = useSmoothScroll();
  const { scrolled, mobileOpen, setMobileOpen, progressRef, isActive } =
    useHeaderState(pathname);

  return (
    <>
      <header className="fixed inset-x-0 top-0 z-50 pointer-events-none px-3 pt-2.5 sm:px-6 sm:pt-3 flex justify-center">
        <div
          className={cn(
            "relative mx-auto flex h-(--nav-height) w-full max-w-5xl items-center justify-between gap-3 sm:gap-6 rounded-full px-3 sm:px-4 pointer-events-auto transition-all duration-300",
            "after:pointer-events-none after:absolute after:inset-x-12 after:top-0 after:h-px after:bg-gradient-to-r after:from-transparent after:via-white/[0.14] after:to-transparent",
            scrolled
              ? "border border-white/[0.08] bg-[#08080a]/70 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.09),0_14px_36px_-6px_rgba(0,0,0,0.85)] backdrop-blur-2xl backdrop-saturate-150"
              : "border border-white/[0.06] bg-[#08080a]/45 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.07),0_8px_24px_-4px_rgba(0,0,0,0.5)] backdrop-blur-xl backdrop-saturate-150 hover:border-white/[0.09] hover:bg-[#08080a]/60",
          )}
        >
          {/* Read progress bar at bottom of the capsule */}
          <span
            aria-hidden="true"
            className={cn(
              "pointer-events-none absolute inset-x-8 bottom-0 h-[1px] overflow-hidden rounded-full bg-white/[0.03] transition-opacity duration-300",
              scrolled ? "opacity-100" : "opacity-0",
            )}
          >
            <span
              ref={progressRef}
              className="block h-full origin-left bg-gradient-to-r from-brand-500/80 via-brand-400 to-brand-300 shadow-[0_0_6px_rgba(255,107,38,0.45)]"
              style={{ transform: "scaleX(0)" }}
            />
          </span>

          {/* Logo */}
          <BrandLogo
            href="/"
            onClick={(e) => {
              setMobileOpen(false);
              if (pathname === "/" || pathname === "") {
                e.preventDefault();
                scrollTo(0, { duration: 1.2 });
                if (window.location.hash) {
                  window.history.pushState(null, "", "/");
                }
              }
            }}
            className="group flex min-w-0 shrink-0 items-center gap-2 pr-0.5 active:scale-[0.96] cursor-pointer"
            iconClassName="h-7 w-7 shrink-0 transition-transform duration-300 group-hover:scale-105"
            textClassName="font-display text-[15px] font-bold tracking-tight text-ink transition-colors group-hover:text-white whitespace-nowrap"
          />

          {/* Desktop Navigation */}
          <DesktopNav
            isActive={isActive}
            onItemClick={() => setMobileOpen(false)}
          />

          {/* Action buttons */}
          <HeaderActionButtons
            isAuthenticated={isAuthenticated}
            cta={cta}
            mobileOpen={mobileOpen}
            onToggleMobile={() => setMobileOpen((open) => !open)}
          />
        </div>
      </header>

      {/* Floating Animated Mobile Menu */}
      <MobileMenuDrawer
        isOpen={mobileOpen}
        onClose={() => setMobileOpen(false)}
        isActive={isActive}
        isAuthenticated={isAuthenticated}
        cta={cta}
      />
    </>
  );
}
