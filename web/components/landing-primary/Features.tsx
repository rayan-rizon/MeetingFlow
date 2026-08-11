import {
  Braces,
  EyeOff,
  Gauge,
  Languages,
  Layers,
  Radio,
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
      className={`group relative overflow-hidden rounded-2xl border border-hairline-subtle bg-surface-raised p-6 transition-colors duration-300 hover:border-hairline ${className}`}
    >
      {children}
    </article>
  );
}

function TileIcon({ icon: Icon }: { icon: typeof Radio }) {
  return (
    <span className="flex size-10 items-center justify-center rounded-xl border border-hairline-subtle bg-white/[0.03] text-ink-secondary transition-colors duration-300 group-hover:border-brand-400/30 group-hover:text-brand-300">
      <Icon className="size-[18px]" />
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
      className="scroll-mt-24 border-b border-hairline-subtle bg-surface-sunken px-6 py-24 md:px-10"
    >
      <div className="mx-auto max-w-content">
        <div className="max-w-2xl">
          <p className="mf-eyebrow">Features</p>
          <h2 className="mt-4 font-display text-[clamp(1.9rem,4vw,2.75rem)] font-extrabold tracking-tight text-ink">
            Built for the ten seconds that decide the meeting
          </h2>
          <p className="mt-4 text-[15px] leading-relaxed text-ink-secondary">
            Everything here exists to shorten the gap between hearing a question
            and having something worth saying.
          </p>
        </div>

        <div className="mt-14 grid grid-cols-1 gap-4 md:grid-cols-6">
          {/* ── Hybrid transcription — the largest claim gets the largest tile ── */}
          <Tile className="md:col-span-4 md:row-span-2">
            <div
              aria-hidden="true"
              className="pointer-events-none absolute -right-24 -top-24 size-64 rounded-full bg-[radial-gradient(circle,rgb(246_165_13/0.12),transparent_70%)]"
            />
            <TileIcon icon={Radio} />
            <h3 className="mt-5 font-display text-xl font-bold text-ink">
              Local speed. Cloud-level final accuracy.
            </h3>
            <p className="mt-2.5 max-w-md text-[14px] leading-relaxed text-ink-secondary">
              Local Whisper keeps partial words appearing while you speak.
              Deepgram Nova-3 can refine completed lines through OpenRouter, and
              local-only transcription remains available whenever privacy matters
              more than cloud accuracy.
            </p>

            {/* Waveform: a static, decorative reading of the idea above. */}
            <div
              aria-hidden="true"
              className="mt-8 flex h-20 items-end gap-[3px]"
            >
              {[
                18, 34, 52, 71, 44, 88, 61, 96, 40, 74, 55, 82, 30, 66, 92, 48,
                77, 36, 59, 85, 42, 68, 24, 80, 51, 94, 38, 63, 72, 29,
              ].map((height, i) => (
                <span
                  key={i}
                  className="flex-1 rounded-t-[2px] bg-brand-400/45 transition-colors duration-500 group-hover:bg-brand-400/70"
                  style={{ height: `${height}%` }}
                />
              ))}
            </div>
            <p className="mt-3 font-mono text-[11px] uppercase tracking-[0.14em] text-ink-faint">
              Hybrid STT · independent mic + system-audio lanes · local-only option
            </p>
          </Tile>

          {/* ── Stealth overlay ── */}
          <Tile className="md:col-span-2">
            <TileIcon icon={EyeOff} />
            <h3 className="mt-5 font-display text-[15px] font-bold text-ink">
              Invisible to screen share
            </h3>
            <p className="mt-2 text-[13px] leading-relaxed text-ink-tertiary">
              The overlay sets the platform&rsquo;s capture-exclusion flag, so it
              is omitted from shared screens and recordings at the compositor.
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
              <div className="flex gap-4">
                <TileIcon icon={feature.icon} />
                <div className="min-w-0">
                  <h3 className="font-display text-[15px] font-bold text-ink">
                    {feature.title}
                  </h3>
                  <p className="mt-1.5 text-[13px] leading-relaxed text-ink-tertiary">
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
