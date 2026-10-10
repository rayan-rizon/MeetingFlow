import Link from "next/link";
import { ArrowRight, MessageSquare, Plus } from "lucide-react";
import { SectionHeading } from "./SectionHeading";

/**
 * The questions people ask before installing.
 * Compact accordion cards built with native `<details>`.
 */
export const FAQS = [
  {
    q: "How does a personal AI assistant help during a call?",
    a: "Your personal AI assistant transcribes the conversation and suggests answers or talking points while the call is happening. Meeting Flow grounds its live answers in your profile, documents and screen context, then creates a post-call report. Use it for job interviews, freelance client calls, sales calls and presentations.",
  },
  {
    q: "How does it help in job interviews and freelance client calls?",
    a: "For job interviews, add your résumé, role details and relevant examples to your profile so suggested answers reflect your experience. For freelance client calls, add your proposal, scope, pricing and project documents to help you respond to questions and discuss next steps. Meeting Flow assists you personally during the call; review every suggestion for accuracy.",
  },
  {
    q: "Can other people on the call see the overlay?",
    a: "No. macOS excludes the overlay from screen capture at the operating-system level, so it never appears on a shared screen or in a recording. Nothing joins the participant list either—the app reads the audio your machine is already playing rather than dialing into the meeting.",
  },
  {
    q: "How do documents and screen context improve live answers?",
    a: "Add a profile and relevant documents before your call, then use screen analysis when a slide, document, dashboard or coding question needs context. Meeting Flow uses that material alongside the conversation to suggest relevant answers and talking points. Review suggestions against your source material before using them.",
  },
  {
    q: "Which calling apps can I use with my personal AI assistant?",
    a: "Yes. On a supported Mac, Meeting Flow captures your microphone and the call audio playing through your computer. After granting microphone and system-audio permissions, you can use live transcription and AI answers in Microsoft Teams, Zoom, Google Meet, Webex, Slack huddles, Discord and browser calls. Your session transcript and post-call report are available in Meeting Flow.",
  },
  {
    q: "Does my audio leave my machine?",
    a: "You choose. By default, live transcription uses a hybrid route that transcribes your mic locally and streams remote call audio over an encrypted relay for instant multi-speaker accuracy—without recording or storing audio. You can switch to 100% on-device Whisper in Settings at any time so no audio ever leaves your Mac.",
  },
  {
    q: "What happens to my documents and meeting context?",
    a: "Your saved profiles and context stay encrypted and are used only to ground suggestions during your session. They are never used to train external AI models, and you can edit or delete them at any time.",
  },
  {
    q: "Which platforms and OS versions are supported?",
    a: "macOS 14 Sonoma or later on Apple Silicon (M1, M2, M3, or M4). The native Windows 11 build is in active development and coming soon.",
  },
  {
    q: "What happens when my plan credits run out?",
    a: "AI responses pause until your monthly credit allowance resets or you upgrade—nothing is billed automatically and your saved session history stays intact.",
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
          <div className="lg:sticky lg:top-24 lg:self-start">
            <SectionHeading
              align="left"
              badge="FAQ"
              title="Frequently asked"
              accent="questions"
              description="Learn about live answers, document and screen context, meeting platforms, privacy, and pricing."
            />

            <div className="mt-6 flex flex-col gap-2.5 sm:flex-row lg:flex-col">
              <Link
                href="/contact"
                className="group inline-flex min-h-11 items-center gap-2 rounded-full border border-white/[0.05] bg-white/[0.02] px-4 text-[12.5px] font-semibold text-white transition-all hover:border-white/[0.08] hover:bg-white/[0.05] active:scale-95"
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
                className="group rounded-2xl border border-white/[0.05] bg-[#09080e]/80 p-5 shadow-[0_2px_12px_rgba(0,0,0,0.25),inset_0_1px_0_rgba(255,255,255,0.025)] backdrop-blur-sm transition-[border-color,background-color,box-shadow] duration-200 hover:border-white/[0.06] hover:bg-[#121118] hover:shadow-[0_6px_20px_rgba(0,0,0,0.35)] open:border-white/[0.08] open:bg-[#111017] open:shadow-[0_6px_20px_rgba(0,0,0,0.35),inset_0_1px_0_rgba(255,255,255,0.025)]"
              >
                <summary className="flex min-h-11 cursor-pointer select-none list-none items-center justify-between gap-4 rounded-lg text-left [&::-webkit-details-marker]:hidden">
                  <span className="font-display text-base font-bold tracking-[-0.015em] text-[#e6e6ec] transition-colors duration-200 group-hover:text-white group-open:text-white">
                    {item.q}
                  </span>
                  <span
                    aria-hidden="true"
                    className="flex size-7 shrink-0 items-center justify-center rounded-full border border-white/[0.05] bg-white/[0.02] text-ink-secondary transition-all duration-300 group-hover:border-white/[0.08] group-hover:bg-white/[0.06] group-hover:text-white group-open:rotate-45 group-open:border-white/[0.08] group-open:bg-white/[0.06] group-open:text-white"
                  >
                    <Plus className="size-3.5" />
                  </span>
                </summary>
                <p className="mf-reveal max-w-[68ch] pt-3.5 sm:pr-8 text-base leading-[1.65] text-ink-secondary text-pretty selection:bg-brand-500/30 selection:text-white">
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
