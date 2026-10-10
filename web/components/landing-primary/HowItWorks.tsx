import { Check, FileText, Mic, Sparkles, Volume2 } from "lucide-react";
import { GoogleMeetIcon, TeamsIcon, ZoomIcon } from "@/components/ui/platform-icons";
import { SectionHeading } from "./SectionHeading";
import { ShowcaseCard, VignettePanel } from "./ShowcaseCard";

/*
 * Each step shows one moment from a single, continuous example — preparing
 * for a renewal call, joining it, being asked about price, and the report
 * afterwards — so the four cards read as one story rather than four demos.
 */

/* 01 — a saved profile with its documents attached. */
function ContextArt() {
  const files = ["Project proposal.pdf", "Pricing sheet.xlsx", "Talking points"];
  return (
    <VignettePanel>
      <p className="text-[11px] font-medium text-ink-tertiary">Profile</p>
      <p className="mt-0.5 text-[14px] font-semibold text-ink">Acme renewal call</p>
      <ul className="mt-3 space-y-1.5">
        {files.map((file) => (
          <li
            key={file}
            className="flex items-center gap-2.5 rounded-lg border border-white/[0.06] bg-white/[0.025] px-2.5 py-1.5"
          >
            <FileText className="size-3.5 shrink-0 text-ink-tertiary" />
            <span className="flex-1 truncate text-[12.5px] text-ink-secondary">{file}</span>
            <Check className="size-3.5 shrink-0 text-ok" />
          </li>
        ))}
      </ul>
    </VignettePanel>
  );
}

/** Live level bars; heights are fixed so server and client render the same. */
function Level({ tone, delays }: { tone: string; delays: number[] }) {
  return (
    <span className="flex h-4 items-end gap-[3px]">
      {delays.map((delay, i) => (
        <span
          key={i}
          className={`animate-equalizer h-full w-[3px] origin-bottom rounded-full motion-reduce:animate-none ${tone}`}
          style={{ animationDelay: `${delay}s` }}
        />
      ))}
    </span>
  );
}

/* 02 — the call app of your choice, both sides of the audio coming in. */
function CallArt() {
  return (
    <VignettePanel>
      <div className="flex items-center gap-2">
        {[ZoomIcon, GoogleMeetIcon, TeamsIcon].map((Icon, i) => (
          <span
            key={i}
            className="flex size-8 items-center justify-center rounded-full border border-white/[0.07] bg-black"
          >
            <Icon size={15} />
          </span>
        ))}
        <span className="ml-auto inline-flex items-center gap-1.5 rounded-full bg-ok/10 px-2 py-0.5 text-[10.5px] font-semibold text-ok">
          <span className="size-1.5 animate-pulse rounded-full bg-ok" />
          Listening
        </span>
      </div>
      <div className="mt-3.5 space-y-2">
        <div className="flex items-center gap-2.5 rounded-lg border border-white/[0.06] bg-white/[0.025] px-2.5 py-2">
          <Mic className="size-3.5 text-brand-300" />
          <span className="flex-1 text-[12.5px] text-ink">You</span>
          <Level tone="bg-brand-400" delays={[0, 0.3, 0.15, 0.45, 0.2]} />
        </div>
        <div className="flex items-center gap-2.5 rounded-lg border border-white/[0.06] bg-white/[0.025] px-2.5 py-2">
          <Volume2 className="size-3.5 text-sky-400" />
          <span className="flex-1 text-[12.5px] text-ink">Everyone else</span>
          <Level tone="bg-sky-400" delays={[0.2, 0, 0.35, 0.1, 0.4]} />
        </div>
      </div>
    </VignettePanel>
  );
}

/* 03 — a question arrives, the suggested answer streams in under it. */
function AnswerArt() {
  return (
    <div className="w-full max-w-[290px] space-y-2">
      <div className="w-[85%] rounded-2xl rounded-bl-md border border-white/[0.07] bg-white/[0.04] px-3 py-2">
        <p className="text-[10.5px] font-semibold text-sky-400">Sarah · Acme</p>
        <p className="mt-0.5 text-[12.5px] text-ink">Can you match last year&rsquo;s price?</p>
      </div>
      <div className="ml-auto w-[94%] rounded-2xl rounded-br-md border border-brand-400/30 bg-[#140c07] px-3 py-2.5 shadow-[0_10px_30px_-12px_rgba(255,85,0,0.45)]">
        <p className="flex items-center gap-1.5 text-[10.5px] font-semibold text-brand-300">
          <Sparkles className="size-3" />
          Suggested answer
        </p>
        <p className="mt-1 text-[12.5px] leading-snug text-ink">
          Point to the three seats added at no cost &mdash; per seat, it&rsquo;s already 12% lower.
          <span className="mf-caret ml-0.5 inline-block h-3 w-0.5 bg-brand-400 align-middle" />
        </p>
      </div>
    </div>
  );
}

/* 04 — the report waiting after the call. */
function ReviewArt() {
  return (
    <VignettePanel>
      <div className="flex items-baseline justify-between">
        <p className="text-[14px] font-semibold text-ink">Acme renewal</p>
        <p className="text-[11px] text-ink-tertiary tabular">32 min</p>
      </div>
      <ul className="mt-3 space-y-2 text-[12.5px]">
        <li className="flex items-center justify-between">
          <span className="text-ink-secondary">Summary</span>
          <span className="flex items-center gap-1 text-ok">
            <Check className="size-3.5" /> Ready
          </span>
        </li>
        <li className="flex items-center justify-between">
          <span className="text-ink-secondary">Action items</span>
          <span className="font-semibold text-ink tabular">3</span>
        </li>
        <li>
          <div className="flex items-center justify-between">
            <span className="text-ink-secondary">You spoke</span>
            <span className="font-semibold text-ink tabular">42%</span>
          </div>
          <div className="mt-1.5 h-1.5 overflow-hidden rounded-full bg-white/[0.07]">
            <div className="h-full w-[42%] rounded-full bg-brand-400" />
          </div>
        </li>
      </ul>
    </VignettePanel>
  );
}

const steps = [
  {
    art: ContextArt,
    title: "Add your context",
    body: "Save project documents, proposals or your resume to a profile once, so answers reflect your situation.",
  },
  {
    art: CallArt,
    title: "Start any call",
    body: "Join on Zoom, Meet, Teams or any app. Meeting Flow hears both sides — no bot, no invite.",
  },
  {
    art: AnswerArt,
    title: "Get live answers",
    body: "When a question comes up, a suggested answer streams into your private overlay.",
  },
  {
    art: ReviewArt,
    title: "Review afterwards",
    body: "A summary, action items and talk time are ready the moment you hang up.",
  },
];

/**
 * A four-stop timeline. The rail between the step markers is drawn by
 * LandingScrollReveal as the section scrolls through (horizontal at lg,
 * vertical below), lighting each marker as the line reaches it. Without
 * motion the rail and markers simply render fully lit.
 */
export function HowItWorks() {
  return (
    <section
      id="how-it-works"
      className="mf-seam relative isolate scroll-mt-24 border-b border-white/[0.035] bg-[#000000] px-6 py-24 md:px-10 lg:py-32"
    >
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
        <div className="absolute top-1/2 left-1/2 h-[480px] w-[1000px] -translate-x-1/2 -translate-y-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.07),transparent_70%)]" />
      </div>

      <div className="mx-auto max-w-content">
        <SectionHeading
          badge="How it works"
          title="Four steps."
          accent="Zero friction on the call."
          description="No meeting bots in the attendee list, no calendar invites, and no meeting links to paste. Meeting Flow runs on your desktop and listens directly to your system audio."
        />

        <div data-steps className="relative mt-16 lg:mt-20">
          {/* Rail — horizontal through the markers at lg, vertical below */}
          <div
            aria-hidden="true"
            className="absolute top-4 right-[12.5%] left-[12.5%] hidden h-px bg-white/[0.08] lg:block"
          >
            <div
              data-rail-fill="x"
              className="h-full origin-left bg-gradient-to-r from-brand-500 via-brand-400 to-[#ffb37a] shadow-[0_0_12px_rgba(255,85,0,0.8)]"
            />
          </div>
          <div
            aria-hidden="true"
            className="absolute top-4 bottom-4 left-4 w-px bg-white/[0.08] lg:hidden"
          >
            <div
              data-rail-fill="y"
              className="h-full w-full origin-top bg-gradient-to-b from-brand-500 via-brand-400 to-[#ffb37a] shadow-[0_0_12px_rgba(255,85,0,0.8)]"
            />
          </div>

          <ol className="mf-cascade grid grid-cols-1 gap-8 lg:grid-cols-4 lg:gap-4">
            {steps.map((step, i) => {
              const Art = step.art;
              return (
                <li key={step.title} className="relative min-w-0 pl-12 lg:pl-0">
                  {/* Marker */}
                  <div className="absolute top-0 left-0 lg:static lg:flex lg:justify-center">
                    <span className="relative flex size-8 items-center justify-center rounded-full border border-white/[0.1] bg-[#08080a] font-mono text-[11px] font-bold">
                      <span
                        data-step-node
                        aria-hidden="true"
                        className="absolute inset-0 rounded-full border border-brand-300/70 bg-brand-400 shadow-[0_0_22px_rgba(255,85,0,0.65)]"
                      />
                      <span className="relative text-white">{i + 1}</span>
                    </span>
                  </div>

                  <ShowcaseCard
                    className="lg:mt-6"
                    visual={<Art />}
                    title={step.title}
                    body={step.body}
                  />
                </li>
              );
            })}
          </ol>
        </div>
      </div>
    </section>
  );
}
