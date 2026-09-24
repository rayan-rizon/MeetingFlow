import Link from "next/link";
import { ArrowRight, MessageSquare, Plus } from "lucide-react";
import { SectionBadge } from "./SectionBadge";

/**
 * The questions people ask before installing.
 * Compact accordion cards built with native `<details>`.
 */
export const FAQS = [
  {
    q: "What is an invisible AI meeting assistant?",
    a: "An invisible AI meeting assistant listens to a call, transcribes the conversation, and privately shows context-aware answers or talking points without appearing in the participant list or screen share. Meeting Flow runs as a desktop overlay for sales calls, client meetings, team syncs, presentations, lectures, and interviews.",
  },
  {
    q: "Is this only for job interviews?",
    a: "No. Meeting Flow listens to whatever your speakers are playing, so the same live AI assistant works in a sales call, client review, team standup, presentation, pitch, lecture, or interview. Interviews are one supported meeting type, not the product's entire focus.",
  },
  {
    q: "Can other people on the call see the overlay?",
    a: "No. macOS excludes the overlay from screen capture at the operating-system level, so it never appears on a shared screen or in a recording. Nothing joins the participant list either — the app reads audio your machine is already playing rather than dialling into the meeting.",
  },
  {
    q: "Do I have to pay extra for the invisible overlay?",
    a: "No. Stealth is included on every plan, including the free one. Cluely sells the same capability as a $149.99/month tier and ships a visible overlay on its cheaper plans; we do not split the product that way.",
  },
  {
    q: "Which meeting platforms does it work with?",
    a: "All of them. It captures system audio directly instead of integrating with third-party APIs, so Zoom, Google Meet, Microsoft Teams, Webex, Slack huddles, Discord and plain speakerphone calls all work identically with zero setup.",
  },
  {
    q: "Does my audio leave my machine?",
    a: "On the default setting, yes: live transcription streams your enabled audio lanes over an encrypted, authenticated relay, which is what lets an answer arrive the moment a question ends. We do not record or store the audio. You can switch to a fully on-device engine in Settings at any time, and then nothing leaves your machine at all.",
  },
  {
    q: "What happens to my documents and meeting context?",
    a: "Your context is encrypted and used only to ground suggestions during a session. It is never used to train external models, and you can delete your profile and session records at any time.",
  },
  {
    q: "Which platforms and OS versions are supported?",
    a: "macOS 14 Sonoma or later on Apple silicon (M1/M2/M3/M4). The native Windows 11 build is in active development and is coming soon.",
  },
  {
    q: "What happens when my plan credits run out?",
    a: "AI answers pause until your allowance resets — nothing is charged automatically and no sessions are lost. You can review plans and available payment options on the pricing page.",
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
            <SectionBadge className="mb-4">FAQ</SectionBadge>
            <h2 className="font-display text-[clamp(2.2rem,4.5vw,3.4rem)] font-extrabold leading-[1.04] tracking-[-0.035em] text-[#f5f5f7]">
              Frequently asked{" "}
            <span className="text-gradient-brand">
                questions
              </span>
            </h2>
            <p className="mt-4 text-[15px] leading-relaxed text-[#98989f]">
              Everything you need to know about stealth mode, privacy, platform compatibility, and pricing.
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
          <div className="mf-cascade space-y-2.5">
            {FAQS.map((item) => (
              <details
                key={item.q}
                name="home-faq"
                className="group rounded-2xl border border-white/[0.06] bg-white/[0.02] p-4 transition-all duration-200 hover:border-white/[0.12] hover:bg-white/[0.035] open:border-white/[0.12] open:bg-white/[0.035]"
              >
                <summary className="flex cursor-pointer list-none items-center justify-between gap-4 text-left [&::-webkit-details-marker]:hidden">
                  <span className="font-display text-[14.5px] font-bold text-ink transition-colors group-hover:text-white group-open:text-brand-300">
                    {item.q}
                  </span>
                  <span
                    aria-hidden="true"
                    className="flex size-6 shrink-0 items-center justify-center rounded-full border border-white/[0.08] bg-white/[0.04] text-ink-tertiary transition-all duration-300 group-hover:border-brand-400/40 group-hover:text-brand-300 group-open:rotate-45 group-open:border-brand-400/40 group-open:bg-brand-400/10 group-open:text-brand-300"
                  >
                    <Plus className="size-3.5" />
                  </span>
                </summary>
                <p className="mf-reveal pt-2.5 pr-8 text-[13.5px] leading-[1.65] text-ink-secondary">
                  {item.a}
                </p>
              </details>
            ))}
          </div>
        </div>
      </div>
    </section>
  );
}
