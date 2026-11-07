import { SectionHeading } from "./SectionHeading";
import { FeatureShowcase } from "./FeatureShowcase";

import { FeatureDetailArt } from "./FeatureDetailArt";

const DETAILS = [
  {
    variant: "platforms",
    title: "Works on every call app",
    line: "Zoom, Meet, Teams, Webex, Slack and more.",
  },
  {
    variant: "privacy",
    title: "Call audio is never stored",
    line: "Transcribed live, then discarded.",
  },
  {
    variant: "local",
    title: "Transcribe on your Mac",
    line: "On-device mode keeps raw audio local.",
  },
  {
    variant: "pause",
    title: "Pause anytime",
    line: "No listening and no credits used while paused.",
  },
] as const;

export function Features() {
  return (
    <section
      id="features"
      className="mf-seam relative isolate scroll-mt-24 border-b border-white/[0.04] bg-[#030305] bg-grain px-4 py-24 sm:px-6 md:px-10 lg:py-32 [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-white"
    >
      {/* ── Section Atmosphere & Depth ────────────────────────────────────── */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
        {/* Warm amber atmosphere on upper right */}
        <div className="absolute top-1/4 -right-20 h-[650px] w-[650px] rounded-full bg-[radial-gradient(circle,rgba(255,85,0,0.06),transparent_70%)] blur-3xl" />
        {/* Cool slate ambient depth on lower left */}
        <div className="absolute top-2/3 -left-20 h-[650px] w-[650px] rounded-full bg-[radial-gradient(circle,rgba(33,34,53,0.35),transparent_70%)] blur-3xl [html[data-theme=light]_&]:opacity-0" />
        {/* Architectural dot lattice */}
        <div className="absolute inset-0 bg-lattice opacity-20 [mask-image:radial-gradient(ellipse_at_center,black_45%,transparent_75%)]" />
      </div>

      <div className="mx-auto max-w-content">
        <SectionHeading
          badge="Features"
          title="Help in the moment"
          accent="only you can see."
          description="Get private help during the call and review your session afterward."
        />

        <div className="mt-8 lg:mt-12">
          <FeatureShowcase />
        </div>

        <div id="feature-details" className="mt-6 grid scroll-mt-28 gap-4 sm:grid-cols-2 lg:mt-8 lg:grid-cols-4">
          {DETAILS.map(({ variant, title, line }) => (
            <article
              key={title}
              data-feature-tile
              className="min-w-0 overflow-hidden rounded-[22px] border border-white/10 bg-[#0b0b0f] shadow-card [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-[#FFFDF9] [html[data-theme=light]_&]:shadow-[0_4px_20px_rgba(0,0,0,0.04)]"
            >
              <FeatureDetailArt variant={variant} />
              <div className="px-5 pt-4 pb-6">
                <h3 className="font-display text-lg leading-snug font-bold text-white [html[data-theme=light]_&]:text-[#171717]">{title}</h3>
                <p className="mt-1.5 text-sm leading-relaxed text-ink-secondary">{line}</p>
              </div>
            </article>
          ))}
        </div>
      </div>
    </section>
  );
}
