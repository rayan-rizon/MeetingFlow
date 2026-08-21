import {
  EyeOff,
  MessageSquare,
  Mic,
  MonitorUp,
  MoreHorizontal,
  PhoneOff,
  ScreenShare,
  ShieldCheck,
  Sparkles,
  Video,
  ArrowRight,
  LayoutGrid,
  MonitorSmartphone,
  type LucideIcon,
} from "lucide-react";

/**
 * The single claim most visitors arrive wanting to verify: does the person on
 * the other end see this?
 *
 * The answer is spatial, so the explanation is too — the same meeting window
 * drawn twice, where the *only* difference between the two is the thing being
 * explained. Both are built from the same `<MeetingWindow>`, so they cannot
 * drift apart by accident: one is passed an overlay, the other is passed the
 * absence of one.
 *
 * Nothing here is a screenshot. The participant tiles are drawn in SVG — a
 * warm bokeh room and a lit silhouette — rather than stock photographs of
 * people who are not our customers, and the whole figure is built from the
 * site's own tokens, so it cannot fall out of date silently the way a captured
 * image would.
 */

/* ────────────────────────────────────────────────────────────────────────────
   Participant tile
   ──────────────────────────────────────────────────────────────────────────── */

type Participant = {
  id: string;
  label: string;
  /** Two warm room palettes so the two tiles do not read as a duplicate. */
  room: "warm" | "cool";
  speaking?: boolean;
};

/**
 * A person on a video call, drawn rather than photographed: a lamp-lit room
 * behind a rim-lit silhouette. At tile size this reads as a webcam feed while
 * being honest about not being one.
 */
function ParticipantVideo({ room }: { room: Participant["room"] }) {
  const warm = room === "warm";
  const wall = warm ? "#3b2b1a" : "#26221a";
  const wallDeep = warm ? "#150e07" : "#100e09";
  const lamp = warm ? "#ffb85c" : "#ffd08a";
  const skin = warm ? "#8a6a4c" : "#7a6248";
  const cloth = warm ? "#2f2a24" : "#242a33";
  const id = `mf-p-${room}`;

  return (
    <svg
      viewBox="0 0 160 110"
      preserveAspectRatio="xMidYMid slice"
      className="size-full"
      aria-hidden="true"
    >
      <defs>
        <radialGradient id={`${id}-wall`} cx="50%" cy="24%" r="92%">
          <stop offset="0%" stopColor={wall} />
          <stop offset="100%" stopColor={wallDeep} />
        </radialGradient>
        <radialGradient id={`${id}-bokeh`} cx="50%" cy="50%" r="50%">
          <stop offset="0%" stopColor={lamp} stopOpacity="0.5" />
          <stop offset="100%" stopColor={lamp} stopOpacity="0" />
        </radialGradient>
        {/* Key light from one side, so the face has a lit and a shadow half —
            the single detail that stops a head reading as a sphere. */}
        <linearGradient
          id={`${id}-face`}
          x1={warm ? "0.15" : "0.85"}
          y1="0.1"
          x2={warm ? "0.9" : "0.1"}
          y2="0.95"
        >
          <stop offset="0%" stopColor={skin} stopOpacity="0.95" />
          <stop offset="100%" stopColor="#150f0a" stopOpacity="0.95" />
        </linearGradient>
        <linearGradient id={`${id}-cloth`} x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%" stopColor={cloth} />
          <stop offset="100%" stopColor="#0d0c0a" />
        </linearGradient>
        <linearGradient id={`${id}-vig`} x1="0" y1="0.5" x2="0" y2="1">
          <stop offset="0%" stopColor="#000" stopOpacity="0" />
          <stop offset="100%" stopColor="#000" stopOpacity="0.6" />
        </linearGradient>
      </defs>

      <rect width="160" height="110" fill={`url(#${id}-wall)`} />

      {/* Out-of-focus room: a lamp, and a shelf edge to give the wall depth */}
      <circle cx={warm ? 24 : 136} cy="30" r="19" fill={`url(#${id}-bokeh)`} />
      <circle cx={warm ? 142 : 18} cy="66" r="13" fill={`url(#${id}-bokeh)`} opacity="0.55" />
      {/* Torso first, then neck, then head — painter's order */}
      <path
        d="M26 110c0-23 24-36 54-36s54 13 54 36Z"
        fill={`url(#${id}-cloth)`}
      />
      {/* Neck, tucked behind the collar */}
      <path d="M72 80h16V64H72z" fill={`url(#${id}-face)`} opacity="0.8" />
      <ellipse cx="80" cy="55" rx="13.5" ry="15.5" fill={`url(#${id}-face)`} />
      {/* Hairline: a darker cap over the top third of the head */}
      <path
        d="M66.5 52a13.5 15.5 0 0 1 27 0c-4-6-10-8-13.5-8s-9.5 2-13.5 8Z"
        fill="#0f0b07"
        opacity="0.5"
      />

      {/* Rim light down the key side */}
      <path
        d={warm ? "M67.5 50a13.5 15.5 0 0 1 7-12" : "M92.5 50a13.5 15.5 0 0 0-7-12"}
        fill="none"
        stroke={lamp}
        strokeOpacity="0.45"
        strokeWidth="1.5"
        strokeLinecap="round"
      />
      <path
        d={warm ? "M50 104c3-10 12-18 22-21" : "M110 104c-3-10-12-18-22-21"}
        fill="none"
        stroke={lamp}
        strokeOpacity="0.2"
        strokeWidth="1.5"
        strokeLinecap="round"
      />

      {/* Vignette, so the name pill has something to sit on */}
      <rect width="160" height="110" fill={`url(#${id}-vig)`} />
    </svg>
  );
}

/** The green level meter on whoever is currently talking. */
function SignalBars() {
  return (
    <span className="mf-wave flex h-3 items-end gap-[2px]" aria-hidden="true">
      {[5, 9, 12].map((h, i) => (
        <span
          key={i}
          className="w-[2.5px] rounded-[1px] bg-ok"
          style={{ height: `${h}px`, "--i": i } as React.CSSProperties}
        />
      ))}
    </span>
  );
}

function Tile({ person }: { person: Participant }) {
  return (
    <div className="relative aspect-16/11 overflow-hidden rounded-lg border border-white/[0.07] bg-black">
      <ParticipantVideo room={person.room} />

      <span className="absolute bottom-1.5 left-1.5 rounded-md bg-black/65 px-1.5 py-0.5 text-[9.5px] font-medium text-white/90 backdrop-blur-sm">
        {person.label}
      </span>
      {person.speaking ? (
        <span className="absolute bottom-1.5 right-1.5">
          <SignalBars />
        </span>
      ) : null}
    </div>
  );
}

/* ────────────────────────────────────────────────────────────────────────────
   The meeting window
   ──────────────────────────────────────────────────────────────────────────── */

const PEOPLE: Participant[] = [
  { id: "them", label: "Client", room: "warm" },
  { id: "you", label: "You", room: "cool", speaking: true },
];

const CONTROLS: { icon: LucideIcon; label: string }[] = [
  { icon: Mic, label: "Mute" },
  { icon: Video, label: "Stop video" },
  { icon: ScreenShare, label: "Share" },
  { icon: MoreHorizontal, label: "More" },
];

/** The floating answer card — present on one screen only. */
function AnswerOverlay() {
  return (
    <div className="rounded-xl border border-brand-400/40 bg-[rgb(14_13_11/0.96)] p-3.5 shadow-[0_10px_30px_-8px_rgb(0_0_0/0.9),0_0_28px_-10px_rgb(255_194_0/0.35)] backdrop-blur-xl">
      <div className="flex items-center justify-between gap-3">
        <p className="flex items-center gap-1.5 font-display text-[12.5px] font-bold text-brand-300">
          <Sparkles className="size-3.5" />
          AI Response
        </p>
        <span className="flex items-center gap-1.5">
          <span className="relative flex size-1.5">
            <span className="absolute inline-flex size-full animate-ping rounded-full bg-brand-400 opacity-70" />
            <span className="relative inline-flex size-1.5 rounded-full bg-brand-400" />
          </span>
          <span className="font-mono text-[8.5px] uppercase tracking-[0.12em] text-ink-faint">
            Live
          </span>
        </span>
      </div>

      <p className="mt-2 text-[11.5px] leading-[1.6] text-ink-secondary">
        At Northwind I owned the billing migration — we cut reconciliation from
        four days to six hours, with zero disruption to invoicing
        <span className="mf-caret ml-0.5 inline-block h-[11px] w-px translate-y-px bg-brand-300 align-middle" />
      </p>

      <div className="mt-3 flex flex-wrap gap-1.5">
        {["Elaborate", "Give example", "Next point"].map((chip) => (
          <span
            key={chip}
            className="rounded-full border border-brand-400/30 bg-brand-400/[0.06] px-2.5 py-1 text-[9.5px] font-medium text-brand-300/90"
          >
            {chip}
          </span>
        ))}
      </div>
    </div>
  );
}

/**
 * `slot` is what changes between the two renderings. Everything else — chrome,
 * tiles, control bar — is identical by construction, which is the whole point
 * of the figure.
 */
function MeetingWindow({
  slot,
  lit,
  recording = false,
}: {
  slot: React.ReactNode;
  /** The visitor's own screen gets the amber edge; the shared one does not. */
  lit: boolean;
  recording?: boolean;
}) {
  return (
    <div
      className={`overflow-hidden rounded-2xl border bg-[rgb(9_9_11/0.98)] ${
        lit
          ? "border-brand-400/35 shadow-[0_24px_60px_-20px_rgb(0_0_0/0.95),0_0_0_1px_rgb(255_194_0/0.08)]"
          : "border-hairline shadow-[0_24px_60px_-24px_rgb(0_0_0/0.9)]"
      }`}
    >
      {/* ── Chrome ─────────────────────────────────────────────────────── */}
      <div className="flex items-center gap-2 border-b border-hairline-subtle bg-white/[0.02] px-3 py-2.5">
        <ShieldCheck
          className={`size-3.5 shrink-0 ${lit ? "text-ok" : "text-ink-tertiary"}`}
        />
        <span
          aria-hidden="true"
          className={`size-1.5 shrink-0 rounded-full ${
            lit ? "bg-ok shadow-[0_0_6px_rgb(52_211_153/0.9)]" : "bg-ink-faint"
          }`}
        />
        <span className="truncate text-[11.5px] font-medium text-ink-secondary">
          Quarterly account review
        </span>
        <span className="tabular ml-auto shrink-0 font-mono text-[10.5px] text-ink-tertiary">
          22:47
        </span>
        {recording ? (
          <span className="flex shrink-0 items-center gap-1 rounded-full border border-danger/25 bg-danger/10 px-1.5 py-0.5 font-mono text-[8px] font-bold uppercase tracking-[0.1em] text-danger">
            <span className="size-1 rounded-full bg-danger" />
            Rec
          </span>
        ) : null}
        <span className="flex shrink-0 items-center gap-2 text-ink-faint">
          <MessageSquare className="size-3.5" />
          <LayoutGrid className="size-3.5" />
          <MoreHorizontal className="size-3.5" />
        </span>
      </div>

      {/* ── Stage ──────────────────────────────────────────────────────── */}
      <div className="p-2.5">
        <div className="grid grid-cols-2 gap-2">
          {PEOPLE.map((person) => (
            <Tile key={person.id} person={person} />
          ))}
        </div>

        {/* The one difference. A fixed min-height keeps the two windows the
            same size, so the eye reads "something is missing" rather than
            "these are two different screenshots". */}
        <div className="mt-2.5 flex min-h-[152px] flex-col justify-center">
          {slot}
        </div>
      </div>

      {/* ── Control bar ────────────────────────────────────────────────── */}
      <div className="flex items-center gap-3.5 border-t border-hairline-subtle bg-white/[0.015] px-3 py-2.5 sm:gap-5">
        {CONTROLS.map(({ icon: Icon, label }) => (
          <span
            key={label}
            className="flex items-center gap-1.5 text-[10.5px] text-ink-tertiary"
          >
            <Icon className="size-3.5" />
            <span className="hidden sm:inline">{label}</span>
          </span>
        ))}
        <span className="ml-auto flex items-center gap-1.5 rounded-full bg-danger/85 px-3 py-1 text-[10.5px] font-semibold text-white">
          <PhoneOff className="size-3" />
          Leave
        </span>
      </div>
    </div>
  );
}

/** The caption above each window: what you are looking at, and its status. */
function ScreenLabel({
  icon: Icon,
  title,
  status,
  lit,
}: {
  icon: LucideIcon;
  title: string;
  status: string;
  lit: boolean;
}) {
  return (
    <figcaption className="mb-4 flex flex-wrap items-center gap-3">
      <span
        className={`flex size-9 shrink-0 items-center justify-center rounded-full border ${
          lit
            ? "border-brand-400/45 bg-brand-400/[0.08] text-brand-300"
            : "border-hairline bg-white/[0.03] text-ink-tertiary"
        }`}
      >
        <Icon className="size-4" />
      </span>
      <span className="font-display text-[17px] font-bold tracking-tight text-ink">
        {title}
      </span>
      <span
        className={`rounded-full border px-2.5 py-1 text-[11px] font-medium ${
          lit
            ? "border-brand-400/40 bg-brand-400/[0.06] text-brand-300"
            : "border-hairline bg-white/[0.02] text-ink-tertiary"
        }`}
      >
        {status}
      </span>
    </figcaption>
  );
}

export function Stealth() {
  return (
    <section
      id="stealth"
      className="relative isolate scroll-mt-24 overflow-hidden border-b border-hairline-subtle px-6 py-24 md:px-10"
    >
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="mf-aurora absolute left-1/2 top-0 h-[420px] w-[900px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(255_194_0/0.09),transparent_70%)]" />
        <div className="absolute inset-0 bg-lattice opacity-25" />
      </div>

      <div className="mx-auto max-w-content">
        {/* ── Header, centred: the figure below is symmetrical, and a
               left-aligned heading over a symmetrical figure fights it. ──── */}
        <div className="mf-enter mx-auto max-w-2xl text-center">
          <p className="mf-eyebrow inline-flex items-center gap-3">
            <span aria-hidden="true" className="h-px w-8 bg-gradient-to-r from-transparent to-brand-400/60" />
            Stealth
            <span aria-hidden="true" className="h-px w-8 bg-gradient-to-l from-transparent to-brand-400/60" />
          </p>
          <h2 className="mt-4 font-display text-[clamp(2rem,4.6vw,3.1rem)] font-extrabold leading-[1.05] tracking-tight text-ink">
            The same screen,{" "}
            <em className="not-italic text-gradient-brand">twice</em>
          </h2>
          <p className="mx-auto mt-4 max-w-lg text-[15px] leading-relaxed text-ink-secondary">
            The overlay is on your display and missing from the shared stream and
            the recording &mdash; dropped by macOS before a frame ever reaches
            the encoder.
          </p>
        </div>

        {/* ── The figure ─────────────────────────────────────────────────── */}
        <div className="mf-cascade mt-14 grid items-start gap-8 lg:grid-cols-[minmax(0,1fr)_auto_minmax(0,1fr)] lg:gap-6">
          <figure>
            <ScreenLabel
              icon={MonitorSmartphone}
              title="Your display"
              status="Overlay visible to you"
              lit
            />
            <MeetingWindow lit slot={<AnswerOverlay />} />
          </figure>

          {/* ── The mechanism, as a medallion between the two ──────────── */}
          <div
            aria-hidden="true"
            className="flex flex-col items-center gap-4 lg:pt-32"
          >
            <div className="flex items-center gap-2 lg:flex-col">
              <ArrowRight className="size-3.5 rotate-90 text-brand-400/50 lg:rotate-0" />

              <span className="relative flex size-16 items-center justify-center rounded-full border border-brand-400/40 bg-brand-400/[0.06]">
                {/* A pass of light through the ring: frames are filtered here
                    continuously, not once. */}
                <span className="absolute inset-0 animate-pulse rounded-full shadow-[0_0_28px_-4px_rgb(255_194_0/0.45)]" />
                <ShieldCheck className="relative size-7 text-brand-300" />
              </span>

              <ArrowRight className="size-3.5 rotate-90 text-brand-400/50 lg:rotate-0" />
            </div>

            <div className="max-w-[9.5rem] text-center">
              <p className="font-display text-[13px] font-bold leading-tight text-brand-300">
                Capture-excluded overlay
              </p>
              <p className="mt-1 text-[11.5px] leading-snug text-ink-tertiary">
                Removed before sharing
              </p>
            </div>
          </div>

          <figure>
            <ScreenLabel
              icon={MonitorUp}
              title="Shared screen & recording"
              status="Overlay removed"
              lit={false}
            />
            <MeetingWindow
              lit={false}
              recording
              slot={
                // Deliberately empty space with a single quiet caption: the
                // point is not that the overlay moved, it is that nothing was
                // captured where it was.
                <div className="flex flex-col items-center justify-center gap-2.5 py-6 text-center">
                  <EyeOff className="size-6 text-ink-faint" />
                  <p className="text-[11.5px] text-ink-tertiary">
                    Overlay not shown in shared screen
                  </p>
                </div>
              }
            />
          </figure>
        </div>

        {/* ── The second objection, answered in one line ─────────────────── */}
        <div className="mf-enter mt-8 flex flex-col items-start gap-3 rounded-2xl border border-hairline-subtle bg-surface-raised px-5 py-4 sm:flex-row sm:items-center">
          <span className="flex size-9 shrink-0 items-center justify-center rounded-xl border border-brand-400/30 bg-brand-400/[0.08] text-brand-300">
            <ShieldCheck className="size-4" />
          </span>
          <p className="text-[13.5px] leading-relaxed text-ink-secondary">
            <strong className="font-bold text-ink">No bot joins the call.</strong>{" "}
            Meeting Flow reads the audio your own machine is already playing, so
            nothing appears in the participant list &mdash; and the same
            invisibility Cluely sells as a $149.99/month tier is simply how the
            overlay works here, on every plan.
          </p>
        </div>
      </div>
    </section>
  );
}
