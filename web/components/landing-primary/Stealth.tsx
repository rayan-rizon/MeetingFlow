import { EyeOff, MonitorPlay, ScanLine, Video } from "lucide-react";

/**
 * The single claim most people arrive wanting to verify: does the person on
 * the other end see this?
 *
 * It used to be one 13px paragraph inside the feature grid, which is a lot to
 * ask of the reader — the answer is spatial, so the explanation should be too.
 * Two identical screens sit side by side, and the only difference between them
 * is the thing being explained. Nothing here is a screenshot: it is drawn with
 * the same tokens as the rest of the site, so it cannot drift out of date the
 * way a captured image would.
 */

/**
 * Muted stand-ins for meeting participants. Deliberately not stock faces: an
 * initial in a tinted disc, a name pill, and a live indicator on whoever is
 * talking. The first tile is speaking, because the whole figure exists to
 * explain what happens while someone is asking you a question.
 */
const TILES = [
  { id: "a", label: "Interviewer", initial: "R", speaking: true },
  { id: "b", label: "Panelist", initial: "M", speaking: false },
  { id: "c", label: "You", initial: "Y", speaking: false },
  { id: "d", label: "Panelist", initial: "K", speaking: false },
];

/** Three bars on the person currently talking. */
function SpeakingBars() {
  return (
    <span className="mf-wave flex h-2.5 items-end gap-[2px]">
      {[6, 10, 7].map((h, i) => (
        <span
          key={i}
          className="w-[2px] rounded-full bg-ok"
          style={{ height: `${h}px`, "--i": i } as React.CSSProperties}
        />
      ))}
    </span>
  );
}

function ScreenChrome({
  title,
  recording = false,
}: {
  title: string;
  recording?: boolean;
}) {
  return (
    <div className="flex items-center gap-2 border-b border-hairline-subtle bg-white/[0.02] px-3 py-2.5">
      <span className="flex gap-1.5" aria-hidden="true">
        <span className="size-2 rounded-full bg-white/15" />
        <span className="size-2 rounded-full bg-white/15" />
        <span className="size-2 rounded-full bg-white/15" />
      </span>
      <span className="ml-1 truncate font-mono text-[10px] uppercase tracking-[0.12em] text-ink-faint">
        {title}
      </span>
      {recording ? (
        <span className="ml-auto flex shrink-0 items-center gap-1.5 rounded-full border border-danger/25 bg-danger/10 px-1.5 py-0.5 font-mono text-[8px] font-bold uppercase tracking-[0.12em] text-danger">
          <span className="size-1 rounded-full bg-danger" />
          Rec
        </span>
      ) : null}
    </div>
  );
}

function ParticipantGrid() {
  return (
    <div className="grid grid-cols-2 gap-1.5 p-3">
      {TILES.map((tile) => (
        <div
          key={tile.id}
          className={`relative aspect-16/10 overflow-hidden rounded-lg border bg-[radial-gradient(120%_90%_at_50%_0%,rgb(255_255_255/0.07),rgb(255_255_255/0.015))] ${
            tile.speaking ? "border-ok/30" : "border-hairline-subtle"
          }`}
        >
          <span
            aria-hidden="true"
            className="absolute left-1/2 top-1/2 flex size-8 -translate-x-1/2 -translate-y-1/2 items-center justify-center rounded-full bg-white/[0.07] font-mono text-[10px] font-bold text-ink-tertiary"
          >
            {tile.initial}
          </span>

          <span className="absolute inset-x-1 bottom-1 flex items-center justify-between gap-1">
            <span className="truncate rounded bg-black/45 px-1.5 py-0.5 font-mono text-[8px] uppercase tracking-[0.08em] text-ink-tertiary backdrop-blur-sm">
              {tile.label}
            </span>
            {tile.speaking ? <SpeakingBars /> : null}
          </span>
        </div>
      ))}
    </div>
  );
}

/** The floating answer card — the thing that is present on one screen only. */
function Overlay() {
  return (
    <div className="absolute inset-x-4 bottom-4 rounded-xl border border-brand-400/35 bg-[rgb(14_13_11/0.94)] p-3 shadow-pop backdrop-blur-xl">
      <p className="flex items-center gap-1.5 font-mono text-[9px] font-bold uppercase tracking-[0.14em] text-brand-300">
        <span className="relative flex size-1.5">
          <span className="absolute inline-flex size-full animate-ping rounded-full bg-brand-400 opacity-70" />
          <span className="relative inline-flex size-1.5 rounded-full bg-brand-400" />
        </span>
        Drafted for you
      </p>
      <p className="mt-2 text-[11px] leading-relaxed text-ink-secondary">
        At Northwind I owned the billing migration — we cut reconciliation time
        from four days to six hours
        <span className="mf-caret ml-0.5 inline-block h-[11px] w-px translate-y-[1px] bg-brand-300 align-middle" />
      </p>
      <div className="mt-2.5 flex gap-1.5">
        {["Elaborate", "Example"].map((chip) => (
          <span
            key={chip}
            className="rounded-md border border-hairline bg-white/[0.05] px-1.5 py-0.5 font-mono text-[8px] uppercase tracking-[0.1em] text-ink-tertiary"
          >
            {chip}
          </span>
        ))}
      </div>
    </div>
  );
}

export function Stealth() {
  return (
    <section
      id="stealth"
      className="relative isolate scroll-mt-24 overflow-hidden border-b border-hairline-subtle px-6 py-24 md:px-10"
    >
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="mf-aurora absolute left-1/2 top-0 h-[380px] w-[880px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(246_165_13/0.09),transparent_70%)]" />
        <div className="absolute inset-0 bg-lattice opacity-30" />
      </div>

      <div className="mx-auto max-w-content">
        <div className="mf-enter max-w-2xl">
          <p className="mf-eyebrow mf-eyebrow-rule">Stealth</p>
          <h2 className="mt-4 font-display text-[clamp(1.9rem,4vw,2.75rem)] font-extrabold tracking-tight text-ink">
            The same screen, twice
          </h2>
          <p className="mt-4 text-[15px] leading-relaxed text-ink-secondary">
            The overlay sets the operating system&rsquo;s capture-exclusion flag.
            The compositor drops it before a single frame reaches the encoder, so
            it is missing from the shared stream and from the recording &mdash;
            not hidden by a trick that fails when someone records the room.
          </p>
        </div>

        <div className="mf-cascade mt-14 grid items-start gap-5 lg:grid-cols-[1fr_auto_1fr]">
          {/* ── Your display ─────────────────────────────────────────────── */}
          <figure className="group">
            <figcaption className="mb-3 flex items-center gap-2">
              <span className="flex size-7 items-center justify-center rounded-lg border border-brand-400/30 bg-brand-400/10 text-brand-300">
                <MonitorPlay className="size-3.5" />
              </span>
              <span className="font-display text-[13px] font-bold text-ink">
                Your display
              </span>
            </figcaption>
            <div className="relative overflow-hidden rounded-2xl border border-brand-400/25 bg-surface-raised shadow-panel">
              <ScreenChrome title="Meeting · live" />
              <div className="relative pb-28">
                <ParticipantGrid />
                <Overlay />
              </div>
            </div>
          </figure>

          {/* ── The divider carries the actual mechanism ─────────────────── */}
          <div
            aria-hidden="true"
            className="flex items-center justify-center gap-3 lg:h-full lg:flex-col lg:pt-12"
          >
            <span className="h-px flex-1 bg-gradient-to-r from-transparent via-hairline to-transparent lg:h-full lg:w-px lg:bg-gradient-to-b" />
            <span className="relative flex shrink-0 items-center gap-1.5 overflow-hidden rounded-full border border-hairline bg-surface-overlay px-3 py-1.5 font-mono text-[9px] font-bold uppercase tracking-[0.14em] text-ink-tertiary">
              {/* A pass of light travelling through the chip: frames are being
                  filtered here continuously, not once. */}
              <span className="absolute inset-0 -translate-x-full animate-shimmer bg-gradient-to-r from-transparent via-brand-400/25 to-transparent" />
              <ScanLine className="relative size-3" />
              <span className="relative">Compositor</span>
            </span>
            <span className="h-px flex-1 bg-gradient-to-r from-transparent via-hairline to-transparent lg:h-full lg:w-px lg:bg-gradient-to-b" />
          </div>

          {/* ── What everyone else gets ──────────────────────────────────── */}
          <figure>
            <figcaption className="mb-3 flex items-center gap-2">
              <span className="flex size-7 items-center justify-center rounded-lg border border-hairline bg-white/[0.04] text-ink-tertiary">
                <Video className="size-3.5" />
              </span>
              <span className="font-display text-[13px] font-bold text-ink">
                Shared screen &amp; recording
              </span>
            </figcaption>
            <div className="relative overflow-hidden rounded-2xl border border-hairline-subtle bg-surface-raised">
              <ScreenChrome title="Shared to 4 participants" recording />
              <div className="relative pb-28">
                <ParticipantGrid />
                {/*
                  Deliberately an empty outline in exactly the overlay's place:
                  the point is not that it moved, it is that nothing was
                  captured there at all.
                */}
                <div className="absolute inset-x-4 bottom-4 flex h-[104px] items-center justify-center rounded-xl border border-dashed border-hairline-strong">
                  <span className="flex items-center gap-1.5 font-mono text-[9px] font-bold uppercase tracking-[0.14em] text-ink-tertiary">
                    <EyeOff className="size-3" />
                    Nothing captured here
                  </span>
                </div>
              </div>
            </div>
          </figure>
        </div>

        <p className="mt-8 text-[13px] leading-relaxed text-ink-tertiary">
          No bot appears in the participant list, because nothing joins the call
          &mdash; the app reads the audio your own machine is already playing.
        </p>
      </div>
    </section>
  );
}
