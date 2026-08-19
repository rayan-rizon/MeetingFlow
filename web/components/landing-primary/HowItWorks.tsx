import { Brain, Mic, MonitorDown, SlidersHorizontal } from "lucide-react";

const steps = [
  {
    icon: MonitorDown,
    title: "Install and sign in",
    body: "One download for macOS or Windows. Your plan and context sync from your account on first launch.",
  },
  {
    icon: SlidersHorizontal,
    title: "Add your context",
    body: "Paste your resume, the role and the job description once. Every session after that starts already knowing your background.",
  },
  {
    icon: Mic,
    title: "Start the meeting",
    body: "The app captures system audio and your microphone. On-device transcription keeps live text moving while an optional cloud pass refines the final line.",
  },
  {
    icon: Brain,
    title: "Read the answer",
    body: "A response streams into the overlay as the question lands — grounded in your own experience, invisible to everyone else.",
  },
];

export function HowItWorks() {
  return (
    <section
      id="how-it-works"
      className="scroll-mt-24 border-b border-hairline-subtle px-6 py-24 md:px-10"
    >
      <div className="mx-auto max-w-content">
        <div className="max-w-2xl">
          <p className="mf-eyebrow">How it works</p>
          <h2 className="mt-4 font-display text-[clamp(1.9rem,4vw,2.75rem)] font-extrabold tracking-tight text-ink">
            Four steps, then it stays out of your way
          </h2>
          <p className="mt-4 text-[15px] leading-relaxed text-ink-secondary">
            No bot joins the call, no calendar integration, no meeting link to
            paste. It listens to whatever your speakers are playing.
          </p>
        </div>

        {/*
          A numbered rail rather than four floating cards: the sequence is the
          point, and the connecting line makes the order readable at a glance.
        */}
        <ol className="mt-14 grid gap-px overflow-hidden rounded-2xl border border-hairline-subtle bg-hairline-subtle md:grid-cols-2 lg:grid-cols-4">
          {steps.map((step, i) => {
            const Icon = step.icon;
            return (
              <li
                key={step.title}
                className="group relative bg-surface-base p-7 transition-colors duration-300 hover:bg-surface-raised"
              >
                <span className="tabular text-[11px] font-semibold tracking-[0.14em] text-brand-400/70">
                  {String(i + 1).padStart(2, "0")}
                </span>
                <span className="mt-5 flex size-10 items-center justify-center rounded-xl border border-hairline-subtle bg-white/[0.03] text-ink-secondary transition-colors duration-300 group-hover:border-brand-400/30 group-hover:text-brand-300">
                  <Icon className="size-[18px]" />
                </span>
                <h3 className="mt-5 font-display text-[15px] font-bold text-ink">
                  {step.title}
                </h3>
                <p className="mt-2 text-[13px] leading-relaxed text-ink-tertiary">
                  {step.body}
                </p>
              </li>
            );
          })}
        </ol>
      </div>
    </section>
  );
}
