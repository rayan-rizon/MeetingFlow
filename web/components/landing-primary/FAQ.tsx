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
    q: "Which calling apps can I use with my personal AI assistant?",
    a: "Meeting Flow works with Zoom, Google Meet, Microsoft Teams, Webex, Slack huddles, Discord and browser calls. The app runs on macOS 14 or later with Apple silicon (M1–M4). A Windows version is in development.",
  },
  {
    q: "Does my audio leave my machine?",
    a: "You choose. By default, live transcription uses a hybrid route that transcribes your mic locally and streams remote call audio over an encrypted relay for instant multi-speaker accuracy—without recording or storing audio. You can switch to 100% on-device Whisper in Settings at any time so no audio ever leaves your Mac.",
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
      className="mf-seam relative isolate scroll-mt-24 border-b border-white/[0.035] bg-[#000000] px-4 py-16 sm:px-6 md:px-10 md:py-20 [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-white"
    >
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="absolute left-1/4 top-0 h-[400px] w-[600px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.06),transparent_70%)]" />
        <div className="absolute inset-0 bg-lattice opacity-15" />
      </div>

      <div className="mx-auto max-w-content">
        <div className="grid gap-8 lg:grid-cols-[minmax(0,20rem)_minmax(0,1fr)] lg:gap-14">
          {/* Left Column: Heading & Quick Support Link */}
          <div className="flex flex-col items-center text-center lg:items-start lg:text-left lg:sticky lg:top-24 lg:self-start">
            <SectionHeading
              align="left"
              badge="FAQ"
              title="Frequently asked"
              accent="questions"
              description="Answers, supported calling apps, privacy, and plan details."
            />

            <div className="mt-6 flex flex-col items-center justify-center gap-2.5 sm:flex-row lg:flex-col lg:items-start lg:justify-start">
              <Link
                href="/contact"
                className="group inline-flex min-h-11 items-center justify-center gap-2 rounded-full border border-white/10 bg-gradient-to-b from-white/[0.08] to-white/[0.02] px-4 text-[12.5px] font-semibold text-white shadow-btn-3d-dark transition-[transform,background-color,border-color,box-shadow] duration-150 ease-out hover:border-white/15 hover:from-white/[0.12] hover:to-white/[0.04] hover:shadow-btn-3d-dark-hover hover:-translate-y-0.5 active:translate-y-0.5 active:scale-[0.96] active:shadow-btn-3d-dark-active [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:from-white [html[data-theme=light]_&]:to-white [html[data-theme=light]_&]:text-[#171717] [html[data-theme=light]_&]:shadow-[0_2px_8px_rgba(0,0,0,0.04)] [html[data-theme=light]_&]:hover:bg-[#FAF7F2] [html[data-theme=light]_&]:hover:border-black/[0.14]"
              >
                <MessageSquare className="size-3.5 text-white/80 [html[data-theme=light]_&]:text-brand-500" />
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
                className="group rounded-2xl border border-white/[0.05] bg-[#09080e]/80 p-5 shadow-[0_2px_12px_rgba(0,0,0,0.25),inset_0_1px_0_rgba(255,255,255,0.025)] backdrop-blur-sm transition-[border-color,background-color,box-shadow] duration-200 hover:border-white/[0.06] hover:bg-[#121118] hover:shadow-[0_6px_20px_rgba(0,0,0,0.35)] open:border-white/[0.08] open:bg-[#111017] open:shadow-[0_6px_20px_rgba(0,0,0,0.35),inset_0_1px_0_rgba(255,255,255,0.025)] [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-[#FFFDF9] [html[data-theme=light]_&]:shadow-[0_2px_8px_rgba(0,0,0,0.03)] [html[data-theme=light]_&]:hover:border-black/[0.1] [html[data-theme=light]_&]:hover:bg-white [html[data-theme=light]_&]:hover:shadow-[0_4px_16px_rgba(0,0,0,0.05)] [html[data-theme=light]_&]:open:border-brand-400/30 [html[data-theme=light]_&]:open:bg-white [html[data-theme=light]_&]:open:shadow-[0_6px_20px_rgba(255,85,0,0.06)]"
              >
                <summary className="flex min-h-11 cursor-pointer select-none list-none items-center justify-between gap-4 rounded-lg text-left [&::-webkit-details-marker]:hidden">
                  <span className="font-display text-base font-bold tracking-[-0.015em] text-[#e6e6ec] transition-colors duration-200 group-hover:text-white group-open:text-white [html[data-theme=light]_&]:text-[#171717] [html[data-theme=light]_&]:group-open:text-brand-600">
                    {item.q}
                  </span>
                  <span
                    aria-hidden="true"
                    className="flex size-7 shrink-0 items-center justify-center rounded-full border border-white/[0.05] bg-white/[0.02] text-ink-secondary transition-all duration-300 group-hover:border-white/[0.08] group-hover:bg-white/[0.06] group-hover:text-white group-open:rotate-45 group-open:border-white/[0.08] group-open:bg-white/[0.06] group-open:text-white [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-black/[0.03] [html[data-theme=light]_&]:text-[#52525B] [html[data-theme=light]_&]:group-open:border-brand-400/30 [html[data-theme=light]_&]:group-open:bg-brand-50 [html[data-theme=light]_&]:group-open:text-brand-600"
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
