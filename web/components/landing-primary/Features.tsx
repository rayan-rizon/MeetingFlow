import {
  Braces,
  Gauge,
  Languages,
  Layers,
  Radio,
  ScanEye,
  ShieldCheck,
  Sparkles,
} from "lucide-react";

/**
 * One bento grid, replacing what used to be three overlapping feature sections.
 *
 * Layout is a plain 6-column grid with explicit spans per breakpoint — no
 * absolute positioning, no measured heights — so cards cannot overlap or leave
 * holes when text wraps differently.
 */

function Tile({
  className = "",
  children,
}: {
  className?: string;
  children: React.ReactNode;
}) {
  return (
    <article
      className={`mf-sweep mf-lit group relative overflow-hidden rounded-2xl border border-hairline-subtle bg-surface-raised p-6 transition-colors duration-300 hover:border-hairline ${className}`}
    >
      {children}
    </article>
  );
}

/**
 * Nine tiles all carrying the same grey icon well gave the grid no hierarchy —
 * span was the only thing separating a headline claim from a footnote. The
 * tone follows the tile's weight: `lead` for the claim the section is built
 * around, `accent` for the supporting row, `plain` for everything between.
 */
function TileIcon({
  icon: Icon,
  tone = "plain",
}: {
  icon: typeof Radio;
  tone?: "lead" | "accent" | "plain";
}) {
  const styles = {
    lead: "size-11 rounded-xl border-brand-400/35 bg-brand-400/[0.12] text-brand-300",
    accent: "size-9 rounded-lg border-brand-400/20 bg-brand-400/[0.07] text-brand-300/90",
    plain:
      "size-10 rounded-xl border-hairline-subtle bg-white/[0.03] text-ink-secondary group-hover:border-brand-400/30 group-hover:text-brand-300",
  }[tone];

  return (
    <span
      className={`flex shrink-0 items-center justify-center border transition-colors duration-300 ${styles}`}
    >
      <Icon className={tone === "lead" ? "size-5" : "size-[17px]"} />
    </span>
  );
}

const smallFeatures = [
  {
    icon: Languages,
    title: "15+ languages",
    body: "Transcribe and answer in the language the meeting is actually in.",
  },
  {
    icon: Layers,
    title: "Context profiles",
    body: "Separate profiles per role or client, switched from the toolbar.",
  },
  {
    icon: Braces,
    title: "Model fallback",
    body: "If the primary model stalls, the next one picks up mid-stream.",
  },
  {
    icon: ShieldCheck,
    title: "Your data stays yours",
    body: "Nothing you paste is used to train a model. Delete it any time.",
  },
];

export function Features() {
  return (
    <section
      id="features"
      className="mf-seam scroll-mt-24 border-b border-hairline-subtle bg-surface-sunken px-6 py-24 md:px-10"
    >
      <div className="mx-auto max-w-content">
        <div className="mf-enter max-w-2xl">
          <p className="mf-eyebrow mf-eyebrow-rule">Features</p>
          <h2 className="mt-4 font-display text-[clamp(1.9rem,4vw,2.75rem)] font-extrabold tracking-tight text-ink">
            Built for the ten seconds that decide the meeting
          </h2>
          <p className="mt-4 text-[15px] leading-relaxed text-ink-secondary">
            Everything here exists to shorten the gap between hearing a question
            and having something worth saying.
          </p>
        </div>

        <div className="mf-cascade mt-14 grid grid-cols-1 gap-4 md:grid-cols-6">
          {/* ── Hybrid transcription — the largest claim gets the largest tile ── */}
          <Tile className="md:col-span-4 md:row-span-2">
            <div
              aria-hidden="true"
              className="pointer-events-none absolute -right-24 -top-24 size-64 rounded-full bg-[radial-gradient(circle,rgb(246_165_13/0.12),transparent_70%)]"
            />
            <TileIcon icon={Radio} tone="lead" />
            <h3 className="mt-5 font-display text-xl font-bold text-ink">
              Local speed. Cloud-level final accuracy.
            </h3>
            <p className="mt-2.5 max-w-md text-[14px] leading-relaxed text-ink-secondary">
              On-device transcription keeps partial words appearing while you
              speak, and an optional cloud pass refines completed lines.
              On-device-only transcription remains available whenever privacy
              matters more than cloud accuracy.
            </p>

            {/* Waveform: a static, decorative reading of the idea above. */}
            <div
              aria-hidden="true"
              className="mf-wave-hover mt-8 flex h-20 items-end gap-[3px]"
            >
              {[
                18, 34, 52, 71, 44, 88, 61, 96, 40, 74, 55, 82, 30, 66, 92, 48,
                77, 36, 59, 85, 42, 68, 24, 80, 51, 94, 38, 63, 72, 29,
              ].map((height, i) => (
                <span
                  key={i}
                  className="flex-1 rounded-t-[2px] bg-brand-400/45 transition-colors duration-500 group-hover:bg-brand-400/70"
                  style={
                    {
                      height: `${height}%`,
                      "--i": i,
                    } as React.CSSProperties
                  }
                />
              ))}
            </div>
            <div className="mt-4 flex flex-wrap gap-1.5">
              {["Hybrid STT", "Separate mic + system lanes", "Local-only option"].map(
                (spec) => (
                  <span
                    key={spec}
                    className="rounded-md border border-hairline-subtle bg-white/[0.03] px-2 py-1 font-mono text-[10px] uppercase tracking-[0.1em] text-ink-faint"
                  >
                    {spec}
                  </span>
                ),
              )}
            </div>
          </Tile>

          {/*
            ── Screen understanding ──
            The stealth claim used to sit here as a paragraph. It now has its
            own section further down, where it can be shown rather than
            asserted, so this slot carries a capability the page was not
            mentioning at all.
          */}
          <Tile className="md:col-span-2">
            <TileIcon icon={ScanEye} />
            <h3 className="mt-5 font-display text-[15px] font-bold text-ink">
              It can read the shared screen
            </h3>
            <p className="mt-2 text-[13px] leading-relaxed text-ink-tertiary">
              Point it at a diagram, a spreadsheet or a take-home prompt and ask
              about what is on it. Only the window you pick is ever captured.
            </p>
          </Tile>

          {/* ── Latency ── */}
          <Tile className="md:col-span-2">
            <TileIcon icon={Gauge} />
            <h3 className="mt-5 font-display text-[15px] font-bold text-ink">
              Streams, never batches
            </h3>
            <p className="mt-2 text-[13px] leading-relaxed text-ink-tertiary">
              Tokens render as they arrive, so you can start talking before the
              model has finished thinking.
            </p>
          </Tile>

          {/* ── Grounded answers ── */}
          <Tile className="md:col-span-3">
            <TileIcon icon={Sparkles} />
            <h3 className="mt-5 font-display text-[15px] font-bold text-ink">
              Answers from your history, not a template
            </h3>
            <p className="mt-2 text-[13px] leading-relaxed text-ink-tertiary">
              Responses quote the projects and numbers on your own resume. Follow
              up with Elaborate, Give Example or Next Point without losing the
              thread.
            </p>
            <div className="mt-5 flex flex-wrap gap-2">
              {["Elaborate", "Give Example", "Next Point"].map((chip) => (
                <span
                  key={chip}
                  className="rounded-full border border-hairline bg-white/[0.04] px-3 py-1.5 text-[11px] font-semibold text-ink-secondary"
                >
                  {chip}
                </span>
              ))}
            </div>
          </Tile>

          {/* ── Shortcuts ── */}
          <Tile className="md:col-span-3">
            <TileIcon icon={Layers} />
            <h3 className="mt-5 font-display text-[15px] font-bold text-ink">
              Driven from the keyboard
            </h3>
            <p className="mt-2 text-[13px] leading-relaxed text-ink-tertiary">
              Show, hide and restart without ever moving the mouse to a window
              your interviewer might see.
            </p>
            <dl className="mt-5 space-y-2.5">
              {[
                { keys: ["⌥", "Space"], label: "Show / hide overlay" },
                { keys: ["⌘", "N"], label: "New session" },
                { keys: ["⌘", "↵"], label: "Regenerate answer" },
              ].map((row) => (
                <div
                  key={row.label}
                  className="flex items-center justify-between gap-3"
                >
                  <dt className="text-[13px] text-ink-tertiary">{row.label}</dt>
                  <dd className="flex gap-1">
                    {row.keys.map((key) => (
                      <span key={key} className="mf-kbd">
                        {key}
                      </span>
                    ))}
                  </dd>
                </div>
              ))}
            </dl>
          </Tile>

          {/* ── Remaining four, evenly weighted ── */}
          {smallFeatures.map((feature) => (
            <Tile key={feature.title} className="md:col-span-3 lg:col-span-3">
              <div className="flex items-start gap-3.5">
                <TileIcon icon={feature.icon} tone="accent" />
                <div className="min-w-0">
                  <h3 className="font-display text-[14px] font-bold text-ink">
                    {feature.title}
                  </h3>
                  <p className="mt-1 text-[12.5px] leading-relaxed text-ink-tertiary">
                    {feature.body}
                  </p>
                </div>
              </div>
            </Tile>
          ))}
        </div>
      </div>
    </section>
  );
}
