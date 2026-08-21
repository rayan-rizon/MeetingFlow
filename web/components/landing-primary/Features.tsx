import React from "react";
import {
  Briefcase,
  CheckCircle2,
  ChevronRight,
  Code2,
  Database,
  ExternalLink,
  EyeOff,
  FileText,
  Laptop,
  Layers,
  Lock,
  ShieldCheck,
  Smartphone,
  Sparkles,
  Zap,
} from "lucide-react";

/**
 * Custom Brackets Text Icon [ T ] matching the Speech-to-Text icon.
 */
function BracketTextIcon({ className = "size-5" }: { className?: string }) {
  return (
    <svg
      className={className}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      <path d="M7 4H4v16h3" />
      <path d="M17 4h3v16h-3" />
      <path d="M9 8h6" />
      <path d="M12 8v8" />
    </svg>
  );
}

/**
 * Animated speaking bars for meeting participants.
 */
function SpeakingBars() {
  return (
    <span className="flex h-2.5 items-end gap-[2px]">
      {[4, 8, 5].map((h, i) => (
        <span
          key={i}
          className="w-[2px] rounded-full bg-ok animate-pulse"
          style={
            {
              height: `${h}px`,
              animationDelay: `${i * 180}ms`,
              animationDuration: "800ms",
            } as React.CSSProperties
          }
        />
      ))}
    </span>
  );
}

/**
 * Clean silhouette avatar for meeting video tiles.
 */
function ParticipantSilhouette({ isSpeaking = false }: { isSpeaking?: boolean }) {
  return (
    <div
      className={`relative flex size-full items-center justify-center rounded-xl border bg-gradient-to-b from-white/[0.04] to-transparent p-3 transition-colors ${
        isSpeaking
          ? "border-ok/30 shadow-[0_0_12px_rgba(52,211,153,0.1)]"
          : "border-white/[0.05]"
      }`}
    >
      <svg
        className="size-7 text-white/25"
        viewBox="0 0 24 24"
        fill="currentColor"
        aria-hidden="true"
      >
        <circle cx="12" cy="7" r="4" />
        <path d="M4 21v-2a4 4 0 0 1 4-4h8a4 4 0 0 1 4 4v2" />
      </svg>
      {isSpeaking && (
        <span className="absolute bottom-1.5 right-1.5">
          <SpeakingBars />
        </span>
      )}
    </div>
  );
}

/**
 * Premium Feature Card wrapper with luxury dark gradient surface, warm metallic edges, and ambient glow.
 */
function FeatureCard({
  children,
  className = "",
  glowVariant = "default",
}: {
  children: React.ReactNode;
  className?: string;
  glowVariant?: "amber-corner" | "amber-center" | "default";
}) {
  return (
    <article
      className={`group relative flex flex-col justify-between overflow-hidden rounded-[24px] border border-[#2b2722]/80 bg-gradient-to-b from-[#141318]/90 via-[#0d0d11]/95 to-[#07070a]/98 p-5 shadow-[0_0_0_1px_rgba(255,200,100,0.04),0_20px_50px_-15px_rgba(0,0,0,0.9)] backdrop-blur-2xl transition-all duration-300 hover:border-[#d49b29]/40 hover:shadow-[0_0_0_1px_rgba(255,194,0,0.18),0_25px_65px_-15px_rgba(0,0,0,0.95),0_0_35px_rgba(255,194,0,0.09)] md:p-6 ${className}`}
    >
      {/* Specular highlight along top rim */}
      <div
        aria-hidden="true"
        className="pointer-events-none absolute inset-x-0 top-0 h-px bg-gradient-to-r from-transparent via-[#ffd778]/25 to-transparent transition-opacity duration-300 group-hover:via-[#ffd778]/50"
      />

      {/* Ambient warm radial glow */}
      {glowVariant === "amber-corner" && (
        <div
          aria-hidden="true"
          className="pointer-events-none absolute -right-16 -top-16 size-56 rounded-full bg-[radial-gradient(circle,rgba(255,194,0,0.14),transparent_70%)] opacity-70 transition-opacity duration-500 group-hover:opacity-100"
        />
      )}
      {glowVariant === "amber-center" && (
        <div
          aria-hidden="true"
          className="pointer-events-none absolute left-1/2 top-1/2 size-64 -translate-x-1/2 -translate-y-1/2 rounded-full bg-[radial-gradient(circle,rgba(255,194,0,0.1),transparent_70%)] opacity-60 transition-opacity duration-500 group-hover:opacity-100"
        />
      )}
      {glowVariant === "default" && (
        <div
          aria-hidden="true"
          className="pointer-events-none absolute -right-12 -bottom-12 size-48 rounded-full bg-[radial-gradient(circle,rgba(255,194,0,0.06),transparent_70%)] opacity-50 transition-opacity duration-500 group-hover:opacity-90"
        />
      )}

      {children}
    </article>
  );
}

/**
 * Standardized Card Header matching the reference design typography and icon styling.
 */
function FeatureCardHeader({
  icon: Icon,
  title,
  description,
}: {
  icon: React.ComponentType<{ className?: string }>;
  title: string;
  description: string;
}) {
  return (
    <div className="flex items-start gap-3.5 mb-5">
      <span className="flex size-11 shrink-0 items-center justify-center rounded-2xl border border-white/[0.08] bg-gradient-to-b from-white/[0.07] to-white/[0.02] text-[#f2ce80] shadow-[0_2px_10px_rgba(0,0,0,0.6),inset_0_1px_0_rgba(255,255,255,0.1)] transition-all duration-300 group-hover:scale-105 group-hover:border-[#d49b29]/40 group-hover:text-[#ffe29c]">
        <Icon className="size-5" />
      </span>
      <div className="min-w-0 pt-0.5">
        <h3 className="font-display text-[16.5px] font-bold tracking-tight text-ink leading-snug">
          {title}
        </h3>
        <p className="mt-1 text-[13px] leading-relaxed text-[#9a948c]">
          {description}
        </p>
      </div>
    </div>
  );
}

export function Features() {
  return (
    <section
      id="features"
      className="mf-seam relative isolate scroll-mt-24 border-b border-hairline-subtle bg-[#060608] px-6 py-24 md:px-10 lg:py-28"
    >
      {/* Rich ambient background gradients */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
        <div className="absolute -top-32 left-[8%] size-[600px] rounded-full bg-[radial-gradient(circle,rgba(212,155,41,0.12),transparent_70%)] blur-2xl" />
        <div className="absolute top-1/4 right-[5%] size-[550px] rounded-full bg-[radial-gradient(circle,rgba(180,120,30,0.09),transparent_70%)] blur-2xl" />
        <div className="absolute bottom-10 left-1/3 size-[700px] rounded-full bg-[radial-gradient(circle,rgba(212,155,41,0.06),transparent_70%)] blur-3xl" />
        <div className="absolute inset-0 bg-lattice opacity-30" />
      </div>

      <div className="mx-auto max-w-content">
        {/* ── Section Header ── */}
        <div className="mf-enter flex flex-col justify-between gap-6 md:flex-row md:items-end">
          <div>
            <div className="inline-flex items-center gap-2 rounded-full border border-white/10 bg-white/[0.04] px-3.5 py-1.5 shadow-[0_0_14px_rgba(255,194,0,0.08)]">
              <Sparkles className="size-3 text-[#f2ce80] animate-[spin_6s_linear_infinite]" />
              <span className="font-mono text-[11px] font-semibold uppercase tracking-[0.16em] text-[#f2ce80]">
                Features
              </span>
            </div>

            <h2 className="mt-5 font-display text-[clamp(3.2rem,6.8vw,5.5rem)] font-extrabold leading-[0.88] tracking-tight">
              <span className="block bg-gradient-to-br from-[#ffffff] via-[#ede6dd] to-[#bcb2a3] bg-clip-text text-transparent">
                Core
              </span>
              <span className="block bg-gradient-to-br from-[#dfd5c4] via-[#d49b29] to-[#8c6a2e] bg-clip-text text-transparent">
                Features
              </span>
            </h2>
          </div>

          <div className="flex max-w-md items-start gap-4 pb-1">
            <div className="relative flex h-14 w-px shrink-0 bg-gradient-to-b from-[#d49b29] via-[#d49b29]/40 to-transparent">
              <span className="absolute -left-[3.5px] top-0 size-2 rounded-full bg-[#f2ce80] shadow-[0_0_12px_rgba(255,194,0,0.95)] animate-pulse" />
            </div>
            <p className="text-[14px] leading-relaxed text-[#9a948c] sm:text-[14.5px]">
              Meeting Flow captures native system audio, transcribes live conversational turns,
              and streams grounded, sub-second talking points into your private HUD.
            </p>
          </div>
        </div>

        {/* ── 3x2 Bento Visual Grid ── */}
        <div className="mf-cascade mt-14 grid grid-cols-1 gap-5 md:grid-cols-2 lg:grid-cols-3">
          {/* ══════════════════════════════════════════════════════════════════
              CARD 1: Live Code & Technical Assistant
             ══════════════════════════════════════════════════════════════════ */}
          <FeatureCard glowVariant="amber-corner">
            <div>
              <FeatureCardHeader
                icon={Code2}
                title="Live Code &amp; Technical Assistant"
                description="Instant algorithmic solutions, Big-O complexity analysis, and system architecture."
              />

              {/* Inset Code Terminal & Complexity Canvas */}
              <div className="relative flex h-[210px] flex-col justify-between overflow-hidden rounded-2xl border border-white/[0.06] bg-[#070709] p-3.5 shadow-[inset_0_2px_10px_rgba(0,0,0,0.85)]">
                {/* Ambient Code Line Scanner Glide */}
                <div
                  aria-hidden="true"
                  className="mf-animate-active-line pointer-events-none absolute inset-x-2 top-10 h-6 rounded-md bg-gradient-to-r from-[#ffd778]/[0.08] via-[#d49b29]/[0.12] to-transparent"
                />

                {/* Code Editor Header */}
                <div className="relative z-10 flex items-center justify-between border-b border-white/[0.06] pb-2">
                  <div className="flex items-center gap-2">
                    <div className="flex gap-1" aria-hidden="true">
                      <span className="size-1.5 rounded-full bg-danger/60" />
                      <span className="size-1.5 rounded-full bg-[#f2ce80]/60" />
                      <span className="size-1.5 rounded-full bg-ok/60" />
                    </div>
                    <span className="font-mono text-[10.5px] font-medium text-[#c5c0b8]">
                      lru_cache_cluster.py
                    </span>
                  </div>
                  <span className="mf-animate-subtle-pulse rounded-full bg-[#d49b29]/15 border border-[#d49b29]/35 px-2.5 py-0.5 font-mono text-[8.5px] font-bold text-[#f2ce80] shadow-[0_0_10px_rgba(255,194,0,0.12)]">
                    O(1) Get / Put
                  </span>
                </div>

                {/* Inset Code Lines with Syntax Highlighting & Live Caret */}
                <div className="relative z-10 my-1 font-mono text-[11px] leading-[1.6] text-[#ded9cf]">
                  <p>
                    <span className="text-[#d49b29]">class</span>{" "}
                    <span className="text-[#ffd778]">LRUCache</span>:
                  </p>
                  <p className="pl-3 text-[#a19d95]">
                    <span className="text-[#d49b29]">def</span>{" "}
                    <span className="text-[#ffd778]">get</span>(self, key:{" "}
                    <span className="text-[#f2ce80]">str</span>):
                  </p>
                  <p className="pl-6 text-[#c5c0b8]">
                    node = self.map.get(key)
                  </p>
                  <p className="pl-6 text-[#c5c0b8]">
                    self.<span className="text-[#ffd778]">_move_to_head</span>(node)
                  </p>
                  <p className="pl-6 text-[#f2ce80]">
                    <span className="text-[#d49b29]">return</span> node.val
                    <span className="mf-caret ml-1 inline-block h-3 w-0.5 bg-[#f2ce80] align-middle" />
                  </p>
                </div>

                {/* Bottom Complexity & Edge Case Pills */}
                <div className="relative z-10 flex items-center justify-between border-t border-white/[0.05] pt-1.5 font-mono text-[9px]">
                  <div className="flex items-center gap-1.5">
                    <span className="rounded-md border border-white/[0.08] bg-white/[0.03] px-1.5 py-0.5 text-[#c5c0b8] transition-colors hover:border-[#d49b29]/40 hover:text-[#f2ce80]">
                      Time: <strong className="text-[#f2ce80]">O(1)</strong>
                    </span>
                    <span className="rounded-md border border-white/[0.08] bg-white/[0.03] px-1.5 py-0.5 text-[#c5c0b8] transition-colors hover:border-[#d49b29]/40 hover:text-[#f2ce80]">
                      Space: <strong className="text-[#f2ce80]">O(N)</strong>
                    </span>
                  </div>
                  <span className="flex items-center gap-1 text-[#a19d95]">
                    <Sparkles className="size-2.5 text-[#f2ce80]" />
                    Edge cases covered
                  </span>
                </div>
              </div>
            </div>
          </FeatureCard>

          {/* ══════════════════════════════════════════════════════════════════
              CARD 2: Hybrid Speech-to-Text
             ══════════════════════════════════════════════════════════════════ */}
          <FeatureCard glowVariant="default">
            <div>
              <FeatureCardHeader
                icon={BracketTextIcon}
                title="Hybrid Speech-to-Text"
                description="Accurate transcripts with speaker detection, VAD, and real-time turn assembly."
              />

              {/* Inset Transcript Visual */}
              <div className="flex h-[210px] flex-col justify-between rounded-2xl border border-white/[0.06] bg-[#070709] p-4 shadow-[inset_0_2px_10px_rgba(0,0,0,0.85)]">
                {/* Message 1 */}
                <div className="space-y-1">
                  <div className="flex items-center justify-between">
                    <span className="flex items-center gap-1.5 font-mono text-[10.5px] font-semibold text-[#f2ce80]">
                      <span className="size-1.5 rounded-full bg-[#e5ad35] shadow-[0_0_6px_rgba(255,194,0,0.8)]" />
                      You
                    </span>
                    <span className="font-mono text-[10px] text-[#7a7771]">00:12</span>
                  </div>
                  <p className="text-[12px] leading-relaxed text-[#c5c0b8]">
                    We engineered a{" "}
                    <span className="font-semibold text-[#f2ce80]">
                      distributed worker queue
                    </span>{" "}
                    with backpressure to prevent starvation.
                  </p>
                </div>

                {/* Message 2 */}
                <div className="border-t border-white/[0.05] pt-2.5 space-y-1">
                  <div className="flex items-center justify-between">
                    <span className="flex items-center gap-1.5 font-mono text-[10.5px] font-semibold text-[#8e8b85]">
                      <SpeakingBars />
                      Them
                    </span>
                    <span className="font-mono text-[10px] text-[#7a7771]">00:17</span>
                  </div>
                  <p className="text-[12px] leading-relaxed text-[#c5c0b8]">
                    How did you guarantee idempotency across retries?
                    <span className="mf-caret ml-1 inline-block h-3 w-0.5 bg-[#f2ce80] align-middle" />
                  </p>
                </div>

                {/* Refined by AI pill */}
                <div className="pt-1 flex items-center justify-between">
                  <span className="inline-flex items-center gap-1.5 rounded-xl border border-[#d49b29]/30 bg-gradient-to-r from-[#1b1610] to-[#120f0a] px-3 py-1 font-mono text-[10px] font-medium text-[#f2ce80] shadow-[0_0_12px_rgba(255,194,0,0.08)] transition-transform hover:scale-[1.02]">
                    <Sparkles className="size-3 text-[#f2ce80] animate-spin" style={{ animationDuration: "4s" }} />
                    Turn Assembly Active
                  </span>
                  <span className="font-mono text-[9px] text-[#a19d95]">99.4% Accuracy</span>
                </div>
              </div>
            </div>
          </FeatureCard>

          {/* ══════════════════════════════════════════════════════════════════
              CARD 3: Sub-Second Live Answer Stream
             ══════════════════════════════════════════════════════════════════ */}
          <FeatureCard glowVariant="amber-center">
            <div>
              <FeatureCardHeader
                icon={Zap}
                title="Sub-Second Live Answer Stream"
                description="Instant STAR-format talking points, code snippets, and metrics streamed in <1.2s."
              />

              {/* Inset Live Answer HUD Stream */}
              <div className="relative flex h-[210px] flex-col justify-between overflow-hidden rounded-2xl border border-white/[0.06] bg-[#070709] p-3.5 shadow-[inset_0_2px_10px_rgba(0,0,0,0.85)]">
                {/* Detected Question Banner with Light Beam */}
                <div className="relative overflow-hidden rounded-lg border border-[#d49b29]/30 bg-[#1b160e]/85 px-2.5 py-1 text-[10px]">
                  <div
                    aria-hidden="true"
                    className="mf-animate-beam pointer-events-none absolute inset-y-0 w-16 bg-gradient-to-r from-transparent via-[#ffd778]/20 to-transparent"
                  />
                  <div className="relative flex items-center justify-between">
                    <span className="flex items-center gap-1.5 font-mono font-semibold text-[#f2ce80] truncate">
                      <span className="size-1.5 rounded-full bg-[#f2ce80] animate-ping" />
                      Question Detected: Idempotency &amp; Retries
                    </span>
                    <span className="shrink-0 font-mono text-[9px] font-bold text-[#ffd778]">840ms TTFT</span>
                  </div>
                </div>

                {/* Streamed STAR Talking Points */}
                <div className="my-1 space-y-1.5 rounded-xl border border-white/[0.04] bg-white/[0.02] p-2.5 text-[11px] leading-relaxed">
                  <div className="flex items-start gap-1.5 transition-transform duration-200 hover:translate-x-1">
                    <span className="text-[#f2ce80] font-bold">✦</span>
                    <p className="text-[#e2ded7]">
                      <strong className="text-ink">Unique Key:</strong> Pass UUID in headers; verify state before write.
                    </p>
                  </div>
                  <div className="flex items-start gap-1.5 transition-transform duration-200 hover:translate-x-1">
                    <span className="text-[#f2ce80] font-bold">✦</span>
                    <p className="text-[#e2ded7]">
                      <strong className="text-ink">Atomic Lock:</strong> Redis <code className="font-mono text-[9.5px] text-[#ffd778]">SETNX</code> lease with 15s TTL.
                    </p>
                  </div>
                  <div className="flex items-start gap-1.5 transition-transform duration-200 hover:translate-x-1">
                    <span className="text-[#f2ce80] font-bold">✦</span>
                    <p className="text-[#e2ded7]">
                      <strong className="text-ink">Outcome:</strong> Zero double-charges across 4M daily transactions.
                    </p>
                  </div>
                </div>

                {/* Quick Action Chips & Model Status */}
                <div className="flex items-center justify-between pt-0.5">
                  <div className="flex items-center gap-1.5">
                    {["Elaborate", "Code Snippet", "STAR"].map((chip) => (
                      <span
                        key={chip}
                        className="cursor-pointer rounded-md border border-white/[0.08] bg-white/[0.04] px-2 py-0.5 font-mono text-[8.5px] font-medium text-[#c5c0b8] transition-all duration-200 hover:-translate-y-0.5 hover:border-[#d49b29]/50 hover:bg-[#d49b29]/10 hover:text-[#f2ce80]"
                      >
                        {chip}
                      </span>
                    ))}
                  </div>
                  <span className="flex items-center gap-1 font-mono text-[9px] text-[#a19d95]">
                    <Sparkles className="size-2.5 text-[#f2ce80] animate-pulse" />
                    DeepSeek V4 Flash
                  </span>
                </div>
              </div>
            </div>
          </FeatureCard>

          {/* ══════════════════════════════════════════════════════════════════
              CARD 4: Invisible Screen-Share Overlay (Stealth HUD)
             ══════════════════════════════════════════════════════════════════ */}
          <FeatureCard glowVariant="default">
            <div>
              <FeatureCardHeader
                icon={EyeOff}
                title="Invisible Overlay (Stealth HUD)"
                description="Hardware compositor exclusion keeps your HUD 100% invisible on screen shares."
              />

              {/* Inset Meeting Frame with Floating Stealth HUD */}
              <div className="relative flex h-[210px] flex-col overflow-hidden rounded-2xl border border-white/[0.06] bg-[#070709] shadow-[inset_0_2px_10px_rgba(0,0,0,0.85)]">
                {/* Meeting Window Chrome */}
                <div className="flex items-center justify-between border-b border-white/[0.06] bg-white/[0.02] px-3.5 py-2">
                  <div className="flex items-center gap-1.5" aria-hidden="true">
                    <span className="size-2 rounded-full bg-white/20" />
                    <span className="size-2 rounded-full bg-white/20" />
                    <span className="size-2 rounded-full bg-white/20" />
                  </div>
                  <div className="flex items-center gap-2">
                    <span className="font-display text-[10px] font-medium text-[#c5c0b8] truncate max-w-[120px]">
                      Live Technical Round
                    </span>
                    <span className="font-mono text-[9.5px] text-[#7a7771]">28:34</span>
                  </div>
                  <span className="text-[#7a7771] hover:text-ink">
                    <ExternalLink className="size-2.5" />
                  </span>
                </div>

                {/* Participant Video Tiles */}
                <div className="grid flex-1 grid-cols-2 gap-2.5 p-3 pb-12">
                  <ParticipantSilhouette isSpeaking={true} />
                  <ParticipantSilhouette isSpeaking={false} />
                </div>

                {/* Sleek Floating Solid Stealth HUD Card on Bottom Left */}
                <div className="mf-animate-float-hud absolute bottom-3 left-3 z-10 flex items-center gap-2.5 rounded-xl border border-[#d49b29]/40 bg-gradient-to-b from-[#18161e]/98 to-[#0e0d12]/98 px-3.5 py-2 shadow-[0_12px_36px_rgba(0,0,0,0.95),0_0_20px_rgba(255,194,0,0.14)] backdrop-blur-2xl transition-all duration-300 hover:border-[#ffd778]/60 hover:shadow-[0_12px_36px_rgba(0,0,0,0.95),0_0_25px_rgba(255,194,0,0.25)]">
                  <EyeOff className="size-4 text-[#f2ce80] shrink-0 shadow-[0_0_10px_rgba(255,194,0,0.85)]" />
                  <div className="min-w-0">
                    <p className="text-[11px] font-bold text-ink leading-tight">
                      Excluded from Capture
                    </p>
                    <p className="text-[9.5px] text-[#a19d95] leading-tight mt-0.5">
                      Invisible to Zoom, Teams &amp; Recordings
                    </p>
                  </div>
                </div>
              </div>
            </div>
          </FeatureCard>

          {/* ══════════════════════════════════════════════════════════════════
              CARD 5: Resume & Job Profile Grounding
             ══════════════════════════════════════════════════════════════════ */}
          <FeatureCard glowVariant="amber-corner">
            <div>
              <FeatureCardHeader
                icon={Layers}
                title="Resume &amp; Job Profile Grounding"
                description="Answers are tailored to your real background, metrics, and target job description."
              />

              {/* Inset Resume Grounding Matcher */}
              <div className="relative flex h-[210px] flex-col justify-between overflow-hidden rounded-2xl border border-white/[0.06] bg-[#070709] p-3.5 shadow-[inset_0_2px_10px_rgba(0,0,0,0.85)]">
                {/* Passing Stream Beam */}
                <div
                  aria-hidden="true"
                  className="mf-animate-beam pointer-events-none absolute inset-x-0 top-1/2 h-px bg-gradient-to-r from-transparent via-[#ffd778]/35 to-transparent"
                />

                {/* Profile Pill Header */}
                <div className="relative z-10 flex items-center justify-between">
                  <div className="flex items-center gap-1.5 rounded-md border border-white/[0.08] bg-white/[0.03] px-2.5 py-1 transition-colors hover:border-[#d49b29]/40">
                    <FileText className="size-3 text-[#f2ce80]" />
                    <span className="font-mono text-[10px] font-semibold text-[#c5c0b8]">
                      Resume_Senior_SWE.pdf
                    </span>
                  </div>
                  <span className="mf-animate-subtle-pulse rounded-full bg-ok/10 border border-ok/30 px-2.5 py-0.5 font-mono text-[8.5px] font-bold text-ok shadow-[0_0_8px_rgba(52,211,153,0.15)]">
                    98% Grounded
                  </span>
                </div>

                {/* Highlighted Match Details */}
                <div className="relative z-10 space-y-1.5 my-1">
                  <div className="flex items-start gap-2 rounded-lg border border-white/[0.04] bg-white/[0.02] p-2 transition-colors hover:border-white/[0.08]">
                    <Briefcase className="size-3.5 shrink-0 text-[#f2ce80] mt-0.5" />
                    <div className="min-w-0">
                      <p className="text-[10.5px] font-semibold text-ink leading-tight">
                        Target: Staff Infrastructure Engineer
                      </p>
                      <p className="text-[9px] text-[#8e8b85] leading-tight mt-0.5 truncate">
                        Matched: Distributed Systems, Raft, Go, Kubernetes
                      </p>
                    </div>
                  </div>

                  <div className="group/metric rounded-lg border border-[#d49b29]/25 bg-[#d49b29]/[0.06] p-2 text-[10px] text-[#ded9cf] transition-all duration-200 hover:border-[#d49b29]/50 hover:bg-[#d49b29]/[0.1]">
                    <span className="font-mono font-semibold text-[#f2ce80]">Injected Metric: </span>
                    &ldquo;Led migration cutting p99 latency from 450ms to 65ms at 100k QPS&rdquo;
                  </div>
                </div>

                {/* Bottom Assurance Note */}
                <div className="relative z-10 flex items-center justify-between border-t border-white/[0.05] pt-1.5 font-mono text-[9px] text-[#8e8b85]">
                  <span className="flex items-center gap-1 text-[#c5c0b8]">
                    <CheckCircle2 className="size-2.5 text-ok" />
                    Zero Generic Hallucinations
                  </span>
                  <span className="text-[#a19d95]">Custom System Prompt</span>
                </div>
              </div>
            </div>
          </FeatureCard>

          {/* ══════════════════════════════════════════════════════════════════
              CARD 6: Privacy-First Vault & Mobile Sync
             ══════════════════════════════════════════════════════════════════ */}
          <FeatureCard glowVariant="default">
            <div>
              <FeatureCardHeader
                icon={ShieldCheck}
                title="Privacy-First Vault &amp; Mobile Sync"
                description="Local encrypted storage, zero cloud audio retention, and LAN phone mirroring."
              />

              {/* Inset Pipeline Flow Diagram */}
              <div className="flex h-[210px] flex-col justify-between rounded-2xl border border-white/[0.06] bg-[#070709] p-3.5 shadow-[inset_0_2px_10px_rgba(0,0,0,0.85)]">
                {/* 3 Node Pipeline with Animated Stream Connectors */}
                <div className="flex items-center justify-between gap-1.5 sm:gap-2">
                  {/* Node 1: Laptop */}
                  <div className="flex flex-1 flex-col items-center justify-center rounded-xl border border-white/[0.06] bg-white/[0.02] p-2.5 text-center transition-transform duration-200 hover:scale-105">
                    <Laptop className="size-4 text-[#8e8b85]" />
                    <span className="mt-1.5 font-mono text-[9px] font-semibold text-[#8e8b85]">
                      Your Device
                    </span>
                  </div>

                  {/* Flow Connector 1 */}
                  <span className="text-[#f2ce80] text-xs font-mono animate-pulse">&rarr;</span>

                  {/* Node 2: Highlighted On-Device Processing with Warm Glow */}
                  <div className="mf-animate-pulse-glow relative flex flex-1 flex-col items-center justify-center rounded-xl border border-[#d49b29]/50 bg-[#d49b29]/[0.09] p-2.5 text-center shadow-[0_0_24px_rgba(255,194,0,0.18)] transition-transform duration-200 hover:scale-105">
                    <Lock className="size-4 text-[#f2ce80]" />
                    <span className="mt-1.5 font-mono text-[9px] font-bold text-[#f2ce80]">
                      On-Device VAD
                    </span>
                  </div>

                  {/* Flow Connector 2 */}
                  <span className="text-[#f2ce80] text-xs font-mono animate-pulse">&rarr;</span>

                  {/* Node 3: Encrypted Storage */}
                  <div className="flex flex-1 flex-col items-center justify-center rounded-xl border border-white/[0.06] bg-white/[0.02] p-2.5 text-center transition-transform duration-200 hover:scale-105">
                    <Database className="size-4 text-[#8e8b85]" />
                    <span className="mt-1.5 font-mono text-[9px] font-semibold text-[#8e8b85]">
                      Local Vault
                    </span>
                  </div>
                </div>

                {/* Mobile Sync LAN Feature Chip with Ping Animation */}
                <div className="flex items-center justify-between rounded-xl border border-white/[0.05] bg-white/[0.02] px-3 py-2 transition-all duration-200 hover:border-[#d49b29]/35 hover:bg-white/[0.04]">
                  <div className="flex items-center gap-2 min-w-0">
                    <Smartphone className="mf-animate-phone-ping size-3.5 text-[#f2ce80] shrink-0" />
                    <span className="truncate font-mono text-[9.5px] text-[#c5c0b8]">
                      LAN Mobile Sync: Phone Companion
                    </span>
                  </div>
                  <span className="shrink-0 font-mono text-[8.5px] font-semibold text-ok">Zero Cloud Route</span>
                </div>

                {/* Bottom Assurance Note */}
                <div className="flex items-center justify-center text-center">
                  <span className="rounded-full border border-[#d49b29]/25 bg-gradient-to-r from-[#18130b] to-[#120f09] px-3 py-0.5 font-mono text-[9px] text-[#c5c0b8] shadow-[0_0_10px_rgba(255,194,0,0.08)]">
                    Zero audio stored or used for AI training
                  </span>
                </div>
              </div>
            </div>
          </FeatureCard>
        </div>
      </div>
    </section>
  );
}
