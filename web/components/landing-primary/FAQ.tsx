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
      className="mf-seam relative isolate scroll-mt-24 border-b border-white/[0.035] bg-[#000000] px-4 py-16 sm:px-6 md:px-10 md:py-20"
    >
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="absolute left-1/4 top-0 h-[400px] w-[600px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.06),transparent_70%)]" />
        <div className="absolute inset-0 bg-lattice opacity-15" />
      </div>

      <div className="mx-auto max-w-content">
        <div className="grid gap-8 lg:grid-cols-[minmax(0,20rem)_minmax(0,1fr)] lg:gap-14">
          {/* Left Column: Heading & Quick Support Link */}
          <div className="mf-enter lg:sticky lg:top-24 lg:self-start">
            <SectionBadge className="mb-4">FAQ</SectionBadge>
            <h2 className="font-display text-[clamp(2.2rem,4.5vw,3.4rem)] font-extrabold leading-[1.04] tracking-[-0.035em] text-white">
              Frequently asked{" "}
              <span className="text-gradient-brand">
                questions
              </span>
            </h2>
            <p className="mt-4 text-[15px] leading-relaxed text-ink-secondary">
              Everything you need to know about stealth mode, privacy, platform compatibility, and pricing.
            </p>

            <div className="mt-6 flex flex-col gap-2.5 sm:flex-row lg:flex-col">
              <Link
                href="/contact"
                className="group inline-flex h-9 items-center gap-2 rounded-full border border-white/[0.05] bg-white/[0.02] px-4 text-[12.5px] font-semibold text-white transition-all hover:border-white/[0.08] hover:bg-white/[0.05] active:scale-95"
              >
                <MessageSquare className="size-3.5 text-white/80" />
                <span>Have a question? Ask us</span>
                <ArrowRight className="size-3 transition-transform duration-200 group-hover:translate-x-0.5" />
              </Link>
            </div>
          </div>

          {/* Right Column: Compact Accordion List */}
          <div className="mf-cascade space-y-3">
            {FAQS.map((item) => (
              <details
                key={item.q}
                name="home-faq"
                className="group rounded-2xl border border-white/[0.05] bg-[#09080e]/80 p-5 shadow-[0_2px_12px_rgba(0,0,0,0.25),inset_0_1px_0_rgba(255,255,255,0.025)] backdrop-blur-sm transition-all duration-200 hover:border-white/[0.06] hover:bg-[#121118] hover:shadow-[0_6px_20px_rgba(0,0,0,0.35)] open:border-white/[0.08] open:bg-[#111017] open:shadow-[0_6px_20px_rgba(0,0,0,0.35),inset_0_1px_0_rgba(255,255,255,0.025)]"
              >
                <summary className="flex cursor-pointer select-none list-none items-center justify-between gap-4 text-left outline-none focus:outline-none [&::-webkit-details-marker]:hidden">
                  <span className="font-display text-[15.5px] font-bold text-[#e6e6ec] transition-colors duration-200 group-hover:text-white group-open:text-white">
                    {item.q}
                  </span>
                  <span
                    aria-hidden="true"
                    className="flex size-7 shrink-0 items-center justify-center rounded-full border border-white/[0.05] bg-white/[0.02] text-ink-secondary transition-all duration-300 group-hover:border-white/[0.08] group-hover:bg-white/[0.06] group-hover:text-white group-open:rotate-45 group-open:border-white/[0.08] group-open:bg-white/[0.06] group-open:text-white"
                  >
                    <Plus className="size-3.5" />
                  </span>
                </summary>
                <p className="mf-reveal pt-3.5 pr-8 text-[13.5px] sm:text-[14px] leading-[1.68] text-ink-secondary selection:bg-brand-500/30 selection:text-white">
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
