import { Briefcase, Headphones, Presentation, Users } from "lucide-react";

const cases = [
  {
    icon: Briefcase,
    title: "Job interviews",
    prompt: "Walk me through a time you disagreed with your manager.",
    answer:
      "Pulls the specific project, the trade-off you argued, and the outcome — from your own resume, not a STAR template.",
  },
  {
    icon: Users,
    title: "Sales calls",
    prompt: "How does this compare to what we already use?",
    answer:
      "Surfaces the differentiator you loaded into context and frames it against the objection actually raised.",
  },
  {
    icon: Presentation,
    title: "Investor pitches",
    prompt: "What are your unit economics at scale?",
    answer:
      "Keeps your real numbers in front of you so the answer stays consistent across every meeting that week.",
  },
  {
    icon: Headphones,
    title: "Client and support calls",
    prompt: "Can you explain why the migration slipped?",
    answer:
      "Turns the timeline you pasted in beforehand into a calm, specific explanation while the client is still talking.",
  },
];

export function UseCases() {
  return (
    <section
      id="use-cases"
      className="scroll-mt-24 border-b border-hairline-subtle px-6 py-24 md:px-10"
    >
      <div className="mx-auto max-w-content">
        <div className="mf-enter max-w-2xl">
          <p className="mf-eyebrow mf-eyebrow-rule">Use cases</p>
          <h2 className="mt-4 font-display text-[clamp(1.9rem,4vw,2.75rem)] font-extrabold tracking-tight text-ink">
            Where the pause costs you something
          </h2>
          <p className="mt-4 text-[15px] leading-relaxed text-ink-secondary">
            The same loop every time: it hears the question, finds the relevant
            part of your context, and writes something you would have said with
            another thirty seconds.
          </p>
        </div>

        <div className="mf-cascade mt-14 grid gap-4 md:grid-cols-2">
          {cases.map(({ icon: Icon, title, prompt, answer }) => (
            <article
              key={title}
              className="mf-sweep mf-lit group relative overflow-hidden rounded-2xl border border-hairline-subtle bg-surface-raised p-6 transition-all duration-300 hover:-translate-y-0.5 hover:border-hairline"
            >
              <div className="flex items-center gap-3">
                <span className="flex size-9 items-center justify-center rounded-lg border border-hairline-subtle bg-white/[0.03] text-ink-secondary transition-colors duration-300 group-hover:border-brand-400/30 group-hover:text-brand-300">
                  <Icon className="size-4" />
                </span>
                <h3 className="font-display text-[15px] font-bold text-ink">
                  {title}
                </h3>
              </div>

              {/* Question / answer pairing, mirroring the app's own overlay. */}
              <div className="mt-5 space-y-2.5">
                <p className="rounded-xl border border-info/20 bg-info/[0.05] px-4 py-3 text-[13px] leading-relaxed text-ink-secondary">
                  <span className="mr-1.5 font-mono text-[11px] font-bold uppercase tracking-[0.1em] text-info">
                    Heard
                  </span>
                  {prompt}
                </p>
                <p className="rounded-xl border border-brand-400/20 bg-brand-400/[0.05] px-4 py-3 text-[13px] leading-relaxed text-ink-secondary">
                  <span className="mr-1.5 font-mono text-[11px] font-bold uppercase tracking-[0.1em] text-brand-300">
                    Drafted
                  </span>
                  {answer}
                </p>
              </div>
            </article>
          ))}
        </div>
      </div>
    </section>
  );
}
