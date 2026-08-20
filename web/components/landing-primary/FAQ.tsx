import Link from "next/link";
import { ArrowRight, MessageSquare, Plus } from "lucide-react";
import { SectionBadge } from "./SectionBadge";

/**
 * The questions people ask before installing.
 * Compact accordion cards built with native `<details>`.
 */
const FAQS = [
  {
    q: "Can other people on the call see the copilot overlay?",
    a: "No. The overlay is excluded from screen capture by macOS at the operating system level, so it never appears on shared screens or recordings. Nothing joins the meeting participant list — the app reads audio your machine is already playing.",
  },
  {
    q: "Which meeting platforms does it work with?",
    a: "All of them. It captures system audio directly rather than integrating with third-party APIs. Zoom, Google Meet, Microsoft Teams, Webex, Slack huddles, Discord, and speakerphone calls all work identically with zero setup.",
  },
  {
    q: "Does my audio leave my machine?",
    a: "Live transcription runs on-device by default. When the cloud pass is enabled to refine accuracy, audio lanes are transmitted over an encrypted, authenticated relay. You can force 100% on-device mode anytime.",
  },
  {
    q: "What happens to my résumé and context?",
    a: "Your context is encrypted and used strictly to ground suggestions in real-time. It is never used to train external models, and you can delete your profile and session records at any time.",
  },
  {
    q: "Which platforms and OS versions are supported?",
    a: "macOS 13 Ventura or later (both Apple Silicon M1/M2/M3/M4 and Intel). The native Windows 11 build is currently in active development.",
  },
  {
    q: "What happens when I run out of credits?",
    a: "AI answer generation pauses until your monthly allowance resets. No automatic charges occur and no sessions are lost. You can upgrade anytime or purchase non-expiring credit packs.",
  },
];

export function FAQ() {
  return (
    <section
      id="faq"
      className="mf-seam scroll-mt-24 border-b border-hairline-subtle bg-surface-sunken px-4 py-12 sm:px-6 md:px-10 md:py-16"
    >
      <div className="mx-auto max-w-content">
        <div className="grid gap-8 lg:grid-cols-[minmax(0,20rem)_minmax(0,1fr)] lg:gap-14">
          {/* Left Column: Heading & Quick Support Link */}
          <div className="mf-enter lg:sticky lg:top-24 lg:self-start">
            <SectionBadge className="mb-3.5">FAQ</SectionBadge>
            <h2 className="font-display text-[clamp(1.75rem,3.5vw,2.4rem)] leading-[1.12] font-extrabold tracking-tight text-ink">
              Frequently asked{" "}
              <span className="text-gradient-brand">questions</span>
            </h2>
            <p className="mt-2.5 text-[14px] leading-relaxed text-ink-secondary">
              Everything you need to know before installing. For billing questions, check our pricing page.
            </p>

            <div className="mt-5 flex flex-col gap-2.5 sm:flex-row lg:flex-col">
              <Link
                href="/contact"
                className="group inline-flex h-9 items-center gap-2 rounded-full border border-white/[0.08] bg-white/[0.03] px-4 text-[12.5px] font-semibold text-ink transition-all hover:border-white/[0.18] hover:bg-white/[0.08] active:scale-95"
              >
                <MessageSquare className="size-3.5 text-brand-400" />
                <span>Have a question? Ask us</span>
                <ArrowRight className="size-3 transition-transform duration-200 group-hover:translate-x-0.5" />
              </Link>
            </div>
          </div>

          {/* Right Column: Compact Accordion List */}
          <dl className="mf-cascade space-y-2.5">
            {FAQS.map((item) => (
              <details
                key={item.q}
                name="home-faq"
                className="group rounded-2xl border border-white/[0.06] bg-white/[0.02] p-4 transition-all duration-200 hover:border-white/[0.12] hover:bg-white/[0.035] open:border-white/[0.12] open:bg-white/[0.035]"
              >
                <summary className="flex cursor-pointer list-none items-center justify-between gap-4 text-left [&::-webkit-details-marker]:hidden">
                  <dt className="font-display text-[14.5px] font-bold text-ink transition-colors group-hover:text-white group-open:text-brand-300">
                    {item.q}
                  </dt>
                  <span
                    aria-hidden="true"
                    className="flex size-6 shrink-0 items-center justify-center rounded-full border border-white/[0.08] bg-white/[0.04] text-ink-tertiary transition-all duration-300 group-hover:border-brand-400/40 group-hover:text-brand-300 group-open:rotate-45 group-open:border-brand-400/40 group-open:bg-brand-400/10 group-open:text-brand-300"
                  >
                    <Plus className="size-3.5" />
                  </span>
                </summary>
                <dd className="mf-reveal pt-2.5 pr-8 text-[13.5px] leading-[1.65] text-ink-secondary">
                  {item.a}
                </dd>
              </details>
            ))}
          </dl>
        </div>
      </div>
    </section>
  );
}

