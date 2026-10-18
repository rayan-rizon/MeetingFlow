import { Lock, Pause, ShieldCheck, type LucideIcon } from "lucide-react";
import { GoogleMeetIcon, SlackIcon, TeamsIcon, WebexIcon, ZoomIcon } from "@/components/ui/platform-icons";
import { SectionHeading } from "./SectionHeading";
import { FeatureShowcase } from "./FeatureShowcase";

/**
 * Features: one large showcase stage (each feature's real-app clip at full
 * width, so the UI is legible) and a row of compact details underneath.
 */

/* Elevated card with subtle gradient surface, crisp rim, and responsive hover lift. */
const CARD =
  "group relative isolate flex min-w-0 flex-col overflow-hidden rounded-[22px] border border-white/[0.08] bg-gradient-to-b from-[#0b0b0f] to-[#060608] px-4 py-5 shadow-card transition-all duration-300 hover:border-white/[0.16] hover:shadow-panel hover:-translate-y-0.5 sm:px-6 sm:py-6";

const PLATFORMS = [ZoomIcon, GoogleMeetIcon, TeamsIcon, WebexIcon, SlackIcon];

const DETAILS: Array<{ icon: LucideIcon; title: string; line: string }> = [
  { icon: ShieldCheck, title: "Call audio is never stored", line: "Transcribed live, then discarded." },
  { icon: Lock, title: "Transcribe on your Mac", line: "On-device mode keeps raw audio local." },
  { icon: Pause, title: "Pause anytime", line: "No listening and no credits used while paused." },
];

function DetailIcon({ icon: Icon }: { icon: LucideIcon }) {
  return (
    <span className="flex size-9 items-center justify-center rounded-xl border border-ok/20 bg-ok/10 text-ok">
      <Icon className="size-[18px]" />
    </span>
  );
}

export function Features() {
  return (
    <section
      id="features"
      className="mf-seam relative isolate scroll-mt-24 border-b border-white/[0.04] bg-[#030305] bg-grain px-4 py-24 sm:px-6 md:px-10 lg:py-32"
    >
      {/* ── Section Atmosphere & Depth ────────────────────────────────────── */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
        {/* Warm amber atmosphere on upper right */}
        <div className="absolute top-1/4 -right-20 h-[650px] w-[650px] rounded-full bg-[radial-gradient(circle,rgba(255,85,0,0.06),transparent_70%)] blur-3xl" />
        {/* Cool slate ambient depth on lower left */}
        <div className="absolute top-2/3 -left-20 h-[650px] w-[650px] rounded-full bg-[radial-gradient(circle,rgba(33,34,53,0.35),transparent_70%)] blur-3xl" />
        {/* Architectural dot lattice */}
        <div className="absolute inset-0 bg-lattice opacity-20 [mask-image:radial-gradient(ellipse_at_center,black_45%,transparent_75%)]" />
      </div>

      <div className="mx-auto max-w-content">
        <SectionHeading
          badge="Features"
          title="Help in the moment"
          accent="only you can see."
          description="Everything appears in a private overlay on your screen."
        />

        <div className="mt-14 lg:mt-16">
          <FeatureShowcase />
        </div>

        <div className="mt-5 grid grid-cols-2 gap-3 lg:mt-8 lg:grid-cols-4 lg:gap-4">
          {/* Phones: one row, text left and the apps as an overlapping stack right.
              Wider: the apps sit on top like the other cards' icons. */}
          <article
            data-feature-tile
            className={`${CARD} col-span-2 flex-row items-center justify-between gap-4 sm:col-span-1 sm:flex-col sm:items-start sm:justify-start sm:gap-0`}
          >
            <div className="order-2 flex shrink-0 items-center -space-x-2 sm:order-1 sm:space-x-2">
              {PLATFORMS.map((Icon, i) => (
                <span
                  key={i}
                  className="flex size-9 items-center justify-center rounded-full border border-white/[0.08] bg-[#0d0d10] ring-[3px] ring-[#050506] sm:rounded-xl sm:bg-white/[0.03] sm:ring-0"
                >
                  <Icon size={17} />
                </span>
              ))}
            </div>
            <div className="order-1 min-w-0 sm:order-2">
              <h3 className="font-display text-[15.5px] leading-snug font-bold tracking-[-0.015em] text-white sm:mt-5 sm:text-[17px]">Works on every call app</h3>
              <p className="mt-1 text-[13px] leading-snug text-ink-secondary sm:text-[14px]">Zoom, Meet, Teams, Webex, Slack and more.</p>
            </div>
          </article>
          {DETAILS.map((d, i) => (
            <article
              key={d.title}
              data-feature-tile
              className={i === DETAILS.length - 1 ? `${CARD} col-span-2 sm:col-span-1` : CARD}
            >
              <DetailIcon icon={d.icon} />
              <h3 className="mt-4 font-display text-[15.5px] leading-snug font-bold tracking-[-0.015em] text-white sm:mt-5 sm:text-[17px]">{d.title}</h3>
              <p className="mt-1 text-[13px] leading-snug text-ink-secondary sm:text-[14px]">{d.line}</p>
            </article>
          ))}
        </div>
      </div>
    </section>
  );
}
