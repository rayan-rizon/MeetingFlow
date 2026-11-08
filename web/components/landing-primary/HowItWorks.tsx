import { SectionHeading } from "./SectionHeading";
import { HowItWorksPlayer } from "./HowItWorksPlayer";

/**
 * One interview from prep to follow-up, played as four chapters on a single
 * animated stage (see HowItWorksPlayer). The words stay short on purpose:
 * the stage does the explaining.
 */
export function HowItWorks() {
  return (
    <section
      id="how-it-works"
      className="mf-seam relative isolate scroll-mt-24 border-b border-white/[0.04] bg-[#020204] bg-grain px-4 py-24 sm:px-6 md:px-10 lg:py-32 [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-[#FFF7ED]"
    >
      {/* ── Section Atmosphere & Stage Lighting ─────────────────────────── */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
        {/* Central stage glow grounding the interactive player */}
        <div className="absolute top-1/2 left-1/2 h-[720px] w-[1200px] -translate-x-1/2 -translate-y-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.07),transparent_70%)] blur-2xl" />
        {/* Upper heading atmosphere */}
        <div className="absolute top-0 left-1/2 h-[400px] w-[750px] -translate-x-1/2 -translate-y-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(33,34,53,0.35),transparent_70%)] blur-3xl [html[data-theme=light]_&]:opacity-0" />
        {/* Architectural dot lattice */}
        <div className="absolute inset-0 bg-lattice opacity-20 [mask-image:radial-gradient(ellipse_at_center,black_40%,transparent_75%)]" />
      </div>

      <div className="mx-auto max-w-content">
        <SectionHeading
          badge="How it works"
          title="From prep to follow-up,"
          accent="in four steps."
          description="Meeting Flow runs on your Mac and listens to both sides of the call."
        />
        <HowItWorksPlayer />
      </div>
    </section>
  );
}
