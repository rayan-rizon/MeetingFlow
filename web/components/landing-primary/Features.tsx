import {
  EyeOff,
  Lock,
  Pause,
  ScanText,
  ShieldCheck,
  Smartphone,
  WandSparkles,
  type LucideIcon,
} from "lucide-react";
import { cn } from "@/lib/utils";
import { SectionHeading } from "./SectionHeading";
import { SiteClip } from "./SiteClip";

/**
 * Each feature is a looping clip of the real app doing it (rendered from
 * videos/site-clips), a short title and one line. The screen-share
 * comparison leads because it's the thing people most need to see.
 */

/* Near-black card with a lit top edge; the border warms on hover. */
const CARD =
  "group relative isolate flex min-w-0 flex-col overflow-hidden rounded-[26px] border border-white/[0.06] bg-[#050506] shadow-[inset_0_1px_0_0_rgba(255,255,255,0.06),0_30px_60px_-30px_rgba(0,0,0,0.9)] transition-colors duration-300 hover:border-brand-400/25";

function CardGlow() {
  return (
    <span
      aria-hidden="true"
      className="pointer-events-none absolute inset-x-0 top-0 -z-10 h-px bg-gradient-to-r from-transparent via-white/20 to-transparent opacity-60 transition-opacity duration-300 group-hover:via-brand-400/60 group-hover:opacity-100"
    />
  );
}

/** The clip runs edge to edge and fades into the card under it. */
function ClipStage({ clip, label, className }: { clip: string; label: string; className?: string }) {
  return (
    <div className={cn("relative aspect-[16/10] overflow-hidden bg-black", className)}>
      <SiteClip name={clip} label={label} loop />
      <span
        aria-hidden="true"
        className="pointer-events-none absolute inset-x-0 bottom-0 h-1/4 bg-gradient-to-t from-[#050506] to-transparent"
      />
    </div>
  );
}

function FeatureIcon({ icon: Icon }: { icon: LucideIcon }) {
  return (
    <span className="flex size-9 shrink-0 items-center justify-center rounded-xl border border-brand-400/20 bg-brand-400/10 text-brand-300">
      <Icon className="size-[18px]" />
    </span>
  );
}

function Tile({
  clip,
  label,
  icon,
  title,
  line,
  className,
}: {
  clip: string;
  label: string;
  icon: LucideIcon;
  title: string;
  line: string;
  className?: string;
}) {
  return (
    <article data-feature-tile className={cn(CARD, className)}>
      <CardGlow />
      <ClipStage clip={clip} label={label} />
      <div className="flex items-start gap-3.5 px-5 pt-3 pb-6 sm:px-6">
        <FeatureIcon icon={icon} />
        <div className="min-w-0">
          <h3 className="font-display text-[19px] font-bold tracking-[-0.02em] text-white">{title}</h3>
          <p className="mt-1 text-[14.5px] leading-snug text-ink-secondary">{line}</p>
        </div>
      </div>
    </article>
  );
}

const PROMISES: Array<{ icon: LucideIcon; title: string; line: string }> = [
  { icon: ShieldCheck, title: "Call audio is never stored", line: "It's transcribed live, then discarded." },
  { icon: Lock, title: "Transcribe on your Mac", line: "Switch to on-device mode for full privacy." },
  { icon: Pause, title: "Pause anytime", line: "No listening and no credits used while paused." },
];

export function Features() {
  return (
    <section
      id="features"
      className="mf-seam relative isolate scroll-mt-24 border-b border-white/[0.035] bg-[#000000] px-4 py-24 sm:px-6 md:px-10 lg:py-32"
    >
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
        <div className="absolute top-1/4 left-1/2 size-[760px] -translate-x-1/2 rounded-full bg-[radial-gradient(circle,rgba(255,85,0,0.07),transparent_70%)] blur-3xl" />
      </div>

      <div className="mx-auto max-w-content">
        <SectionHeading
          badge="Features"
          title="Help in the moment"
          accent="only you can see."
          description="Everything appears in a private overlay on your screen."
        />

        <div className="mt-14 grid grid-cols-1 gap-4 md:grid-cols-2 lg:mt-16 lg:gap-5">
          {/* Lead: copy on a warm-lit panel, the comparison clip beside it */}
          <article
            data-feature-tile
            className={cn(CARD, "md:col-span-2 lg:grid lg:grid-cols-[minmax(0,1fr)_minmax(0,2.1fr)] lg:items-stretch")}
          >
            <CardGlow />
            <div className="relative order-2 flex flex-col justify-center px-6 pt-2 pb-7 sm:px-8 lg:order-1 lg:py-10 lg:pr-6 lg:pl-10">
              <span
                aria-hidden="true"
                className="pointer-events-none absolute -top-24 -left-24 -z-10 hidden size-[420px] rounded-full bg-[radial-gradient(circle,rgba(255,85,0,0.14),transparent_65%)] lg:block"
              />
              <FeatureIcon icon={EyeOff} />
              <h3 className="mt-5 font-display text-[clamp(1.5rem,2.4vw,2.1rem)] leading-[1.08] font-extrabold tracking-[-0.03em] text-white text-balance">
                Hidden when you share your screen
              </h3>
              <p className="mt-3 max-w-[34ch] text-[15.5px] leading-[1.6] text-ink-secondary">
                The overlay is left out of screen shares, window captures and recordings. They see the meeting; you see the answer.
              </p>
              <ul className="mt-6 flex flex-wrap gap-2">
                {["Zoom", "Google Meet", "Teams", "Recordings"].map((item) => (
                  <li
                    key={item}
                    className="rounded-full border border-white/[0.08] bg-white/[0.03] px-3 py-1 text-[12.5px] text-ink-secondary"
                  >
                    {item}
                  </li>
                ))}
              </ul>
            </div>
            <ClipStage
              clip="invisible"
              className="order-1 lg:order-2 lg:self-center lg:[&>span]:hidden"
              label="Side by side: your screen shows the Meeting Flow answer panel, while the shared view shows only the meeting."
            />
          </article>

          <Tile
            clip="refine"
            icon={WandSparkles}
            title="Reshape any answer"
            line="Shorter, add an example, more technical: one click."
            label="Clicking Shorter, then Add example, rewrites the AI response."
          />
          <Tile
            clip="screen"
            icon={ScanText}
            title="Understands your screen"
            line="Code, slides and docs become part of the answer."
            label="A shared coding problem is captured and Screen insight explains the approach and solution."
          />
          <Tile
            clip="phone"
            icon={Smartphone}
            title="Answers on your phone"
            line="Mirror replies to a phone on your Wi-Fi, off camera."
            label="The answer on the laptop appears on a phone through Mobile Sync."
          />

          <article data-feature-tile className={cn(CARD, "justify-center px-6 py-8 sm:px-8")}>
            <CardGlow />
            <span
              aria-hidden="true"
              className="pointer-events-none absolute -right-20 -bottom-24 -z-10 size-[340px] rounded-full bg-[radial-gradient(circle,rgba(52,211,153,0.09),transparent_65%)]"
            />
            <h3 className="font-display text-[19px] font-bold tracking-[-0.02em] text-white">Private by design</h3>
            <ul className="mt-6 divide-y divide-white/[0.06]">
              {PROMISES.map(({ icon: Icon, title, line }) => (
                <li key={title} className="flex gap-4 py-4 first:pt-0 last:pb-0">
                  <span className="flex size-9 shrink-0 items-center justify-center rounded-xl border border-ok/20 bg-ok/10 text-ok">
                    <Icon className="size-[18px]" />
                  </span>
                  <span>
                    <span className="block text-[15.5px] font-semibold text-white">{title}</span>
                    <span className="mt-0.5 block text-[14px] text-ink-secondary">{line}</span>
                  </span>
                </li>
              ))}
            </ul>
          </article>
        </div>
      </div>
    </section>
  );
}
