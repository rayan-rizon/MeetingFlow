"use client";

import Link from "next/link";
import { motion, useInView } from "framer-motion";
import { useRef } from "react";
import { Github, Linkedin, Twitter, Zap } from "lucide-react";
import { appConfig } from "@/lib/config";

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
    { label: "Workspace", href: "/app" },
    { label: "Account Setup", href: "/app/setup" }
  ],
  Support: [
    { label: "Account Access", href: "/sign-in" },
    { label: "Reset Password", href: "/reset-password" },
    { label: "Billing", href: "/app/billing" },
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
        : "/app";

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
      className="bg-[#080808] border-t border-[#141414] py-10 px-6"
    >
      <div className="max-w-7xl mx-auto">
        <div className="grid grid-cols-2 md:grid-cols-5 gap-6 mb-10">
          {/* Brand */}
          <div className="col-span-2 md:col-span-1">
            <div className="flex items-center gap-2.5 mb-4">
              <div className="w-8 h-8 rounded-lg bg-gradient-to-br from-[#f6a50d] to-[#d97706] flex items-center justify-center">
                <Zap size={15} className="text-[#1a0f00] fill-[#1a0f00]" />
              </div>
              <span
                className="text-white"
                style={{ fontFamily: "'Syne', sans-serif", fontWeight: 700, fontSize: "1.1rem" }}
              >
                Meeting<span className="text-[#f6a50d]">Flow</span>
              </span>
            </div>
            <p
              className="text-[#6b7280] leading-relaxed mb-6"
              style={{ fontSize: '0.9rem' }}
            >
              Real-time AI meeting assistant for macOS. Win every meeting, interview, and presentation.
            </p>
            <div className="flex items-center gap-3">
              {socialLinks.map(({ icon: Icon, href, label }) => (
                <a
                  key={label}
                  href={href}
                  target="_blank"
                  rel="noreferrer"
                  aria-label={label}
                  className="w-9 h-9 rounded-lg border border-[#1f1f1f] flex items-center justify-center text-[#6b7280] hover:text-[#f6a50d] hover:border-[#f6a50d]/30 transition-colors"
                >
                  <Icon size={15} />
                </a>
              ))}
            </div>
          </div>

          {/* Links */}
          {Object.entries(footerLinks).map(([category, links]) => (
            <div key={category}>
              <h5
                className="text-white mb-4"
                style={{
                  fontFamily: "'Syne', sans-serif",
                  fontWeight: 600,
                  fontSize: "0.95rem",
                }}
              >
                {category}
              </h5>
              <ul className="space-y-3">
                {links.map((link) => (
                  <li key={`${category}-${link.label}`}>
                    {link.href.startsWith("http") ? (
                      <a
                        href={link.href}
                        target={isExternalDownload ? "_blank" : undefined}
                        rel={isExternalDownload ? "noreferrer" : undefined}
                        className="text-[#6b7280] hover:text-[#f6a50d] transition-colors"
                        style={{ fontSize: '0.9rem' }}
                      >
                        {link.label}
                      </a>
                    ) : (
                      <Link
                        href={link.href}
                        className="text-[#6b7280] hover:text-[#f6a50d] transition-colors"
                        style={{ fontSize: '0.9rem' }}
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

        {/* Bottom bar */}
        <div className="border-t border-[#141414] pt-6 flex flex-col sm:flex-row items-center justify-between gap-4">
          <p
            className="text-[#6b7280]"
            style={{ fontSize: '0.9rem' }}
          >
            © 2025 MeetingFlow, Inc. All rights reserved.
          </p>
          <div className="flex items-center gap-2">
            <div className="w-2 h-2 rounded-full bg-[#22c55e] animate-pulse" />
            <span
              className="text-[#6b7280]"
              style={{ fontSize: '0.9rem' }}
            >
              All systems operational
            </span>
          </div>
        </div>
      </div>
    </motion.footer>
  );
}