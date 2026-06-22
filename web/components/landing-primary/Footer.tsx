"use client";

import Link from "next/link";
import { motion, useInView } from "framer-motion";
import { useRef } from "react";
import { Github, Linkedin, Twitter } from "lucide-react";
import { appConfig } from "@/lib/config";
import { BrandLogo } from "@/components/brand-logo";

const BRAND = "#fed104";

type FooterLink = {
  label: string;
  href: string;
};

const socialLinks = [
  { icon: Twitter, href: appConfig.siteUrl, label: "Twitter" },
  { icon: Github, href: appConfig.siteUrl, label: "GitHub" },
  { icon: Linkedin, href: appConfig.siteUrl, label: "LinkedIn" }
];

const baseFooterLinks: Record<string, FooterLink[]> = {
  Product: [
    { label: "Features", href: "/#features" },
    { label: "How It Works", href: "/#how-it-works" },
    { label: "Pricing", href: "/#pricing" },
    { label: "Privacy", href: "/#privacy" }
  ],
  Company: [
    { label: "Sign In", href: "/sign-in" },
    { label: "Pricing Page", href: "/pricing" },
    { label: "Dashboard", href: "/dashboard" }
  ],
  Support: [
    { label: "Account Access", href: "/sign-in" },
    { label: "Reset Password", href: "/reset-password" },
    { label: "Billing", href: "/dashboard/billing" },
    { label: "Privacy Section", href: "/#privacy" }
  ],
  "Use Cases": [
    { label: "Job Interviews", href: "/#use-cases" },
    { label: "Investor Pitches", href: "/#use-cases" },
    { label: "Sales Calls", href: "/#use-cases" },
    { label: "Board Presentations", href: "/#use-cases" }
  ]
};

export function Footer() {
  const footerRef = useRef(null);
  const inView = useInView(footerRef, { once: true, margin: "-100px" });

  const primaryDownloadHref =
    appConfig.downloads.mac !== "#"
      ? appConfig.downloads.mac
      : appConfig.downloads.windows !== "#"
        ? appConfig.downloads.windows
        : "/dashboard";

  const isExternalDownload = primaryDownloadHref.startsWith("http");

  const footerLinks: Record<string, FooterLink[]> = {
    ...baseFooterLinks,
    Support: [
      ...baseFooterLinks.Support,
      { label: "Download App", href: primaryDownloadHref }
    ]
  };

  return (
    <motion.footer 
      ref={footerRef}
      initial={{ opacity: 0, y: 30 }}
      animate={inView ? { opacity: 1, y: 0 } : {}}
      transition={{ duration: 0.6, ease: "easeOut" }}
      className="relative bg-[#050505] border-t border-white/[0.03] pt-16 pb-8 px-6 overflow-hidden"
    >
      {/* Top glowing line overlay */}
      <div className="pointer-events-none absolute top-0 left-1/2 -translate-x-1/2 w-full max-w-7xl h-px bg-gradient-to-r from-transparent via-[#fed104]/30 to-transparent" />
      {/* Background radial glow */}
      <div className="pointer-events-none absolute top-0 left-1/2 -translate-x-1/2 w-full max-w-5xl h-60 -z-10 opacity-30 bg-[radial-gradient(circle_at_top,rgba(254,209,4,0.06),transparent_70%)]" />

      <div className="max-w-7xl mx-auto relative z-10">
        <div className="grid grid-cols-1 lg:grid-cols-12 gap-8 lg:gap-12 mb-8">
          {/* Brand & Client Info Column (Left) */}
          <div className="lg:col-span-3 space-y-6">
            <div>
              <BrandLogo
                className="mb-4 flex items-center gap-2.5"
                iconClassName="h-8 w-8"
                textClassName="text-white"
              />
              <p
                className="text-[#6b7280] leading-relaxed"
                style={{ fontSize: '0.875rem' }}
              >
                Real-time AI meeting assistant for macOS. Win every meeting, interview, and presentation.
              </p>
            </div>
            
            {/* Social Buttons */}
            <div className="flex items-center gap-3">
              {socialLinks.map(({ icon: Icon, href, label }) => (
                <a
                  key={label}
                  href={href}
                  target="_blank"
                  rel="noreferrer"
                  aria-label={label}
                  className="w-9 h-9 rounded-xl border border-white/5 bg-white/[0.02] flex items-center justify-center text-[#6b7280] hover:text-black hover:bg-[#fed104] hover:border-[#fed104] transition-all duration-300 shadow-sm"
                >
                  <Icon size={16} />
                </a>
              ))}
            </div>
          </div>

          {/* Links columns (Middle) */}
          <div className="lg:col-span-6 grid grid-cols-2 sm:grid-cols-4 gap-8">
            {Object.entries(footerLinks).map(([category, links]) => (
              <div key={category} className="space-y-4">
                <h5
                  className="text-white flex items-center gap-1.5 font-bold uppercase tracking-[0.14em]"
                  style={{
                    fontFamily: "var(--font-display)",
                    fontSize: "0.8rem",
                  }}
                >
                  <span className="w-1 h-1 rounded-full" style={{ background: BRAND }} />
                  {category}
                </h5>
                <ul className="space-y-2.5">
                  {links.map((link) => (
                    <li key={`${category}-${link.label}`}>
                      {link.href.startsWith("http") ? (
                        <a
                          href={link.href}
                          target={isExternalDownload ? "_blank" : undefined}
                          rel={isExternalDownload ? "noreferrer" : undefined}
                          className="group inline-flex items-center text-[#6b7280] hover:text-[#fed104] transition-all duration-300 hover:translate-x-1"
                          style={{ fontSize: '0.875rem' }}
                        >
                          {link.label}
                        </a>
                      ) : (
                        <Link
                          href={link.href}
                          className="group inline-flex items-center text-[#6b7280] hover:text-[#fed104] transition-all duration-300 hover:translate-x-1"
                          style={{ fontSize: '0.875rem' }}
                        >
                          {link.label}
                        </Link>
                      )}
                    </li>
                  ))}
                </ul>
              </div>
            ))}
          </div>

          {/* Call to Action (Right) */}
          <div className="lg:col-span-3 space-y-4">
            <h6 
              className="text-white text-xs font-bold uppercase tracking-[0.18em]"
              style={{ fontFamily: "var(--font-display)" }}
            >
              Get Started
            </h6>
            <div className="rounded-2xl bg-white/[0.02] border border-white/[0.05] p-5">
              <h3 className="text-white font-medium mb-1.5" style={{ fontSize: '1rem' }}>Elevate your meetings.</h3>
              <p className="text-[#6b7280] mb-4" style={{ fontSize: '0.875rem' }}>Join professionals who win every pitch and interview.</p>
              <a 
                href={primaryDownloadHref}
                className="inline-flex w-full items-center justify-center rounded-xl bg-[#fed104] text-black font-semibold px-4 py-2.5 hover:bg-[#fed104]/90 transition-colors shadow-[0_0_20px_rgba(254,209,4,0.2)]"
                style={{ fontSize: '0.875rem' }}
              >
                Start for free
              </a>
            </div>
          </div>
        </div>

        {/* Bottom bar */}
        <div className="border-t border-white/[0.05] pt-8 flex flex-col sm:flex-row items-center justify-between gap-4">
          <p
            className="text-[#6b7280]"
            style={{ fontSize: '0.875rem' }}
          >
            © {new Date().getFullYear()} MeetingFlow, Inc. All rights reserved.
          </p>
          <div className="flex items-center gap-2 rounded-full border border-emerald-500/15 bg-emerald-500/5 px-3.5 py-1 text-xs text-emerald-400">
            <span className="relative flex h-2 w-2">
              <span className="animate-ping absolute inline-flex h-full w-full rounded-full bg-emerald-400 opacity-75"></span>
              <span className="relative inline-flex rounded-full h-2 w-2 bg-emerald-500"></span>
            </span>
            All systems operational
          </div>
        </div>
      </div>
    </motion.footer>
  );
}
