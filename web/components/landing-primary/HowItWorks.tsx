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
      className="mf-seam relative isolate scroll-mt-24 border-b border-white/[0.035] bg-[#000000] px-4 py-24 sm:px-6 md:px-10 lg:py-32"
    >
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
        <div className="absolute top-2/3 left-1/2 h-[520px] w-[1100px] -translate-x-1/2 -translate-y-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.08),transparent_70%)]" />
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
