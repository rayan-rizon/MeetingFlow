import type { Metadata } from "next";
import { Suspense } from "react";
import { Cpu, Mic, ShieldCheck, Sparkles } from "lucide-react";
import { AuthForm } from "@/components/auth/auth-form";

export const metadata: Metadata = {
  title: "Sign in",
  description:
    "Sign in to Meeting Flow to manage your subscription, context profiles, usage, and desktop downloads.",
  robots: { index: false, follow: true },
};

const highlights = [
  {
    icon: Mic,
    badgeStyle:
      "border-orange-500/30 bg-gradient-to-b from-orange-500/15 to-orange-500/5 text-orange-400 shadow-[0_0_20px_rgba(249,115,22,0.2)] group-hover:border-orange-500/50 group-hover:shadow-[0_0_25px_rgba(249,115,22,0.35)]",
    hoverBorder: "hover:border-orange-500/30 hover:shadow-[0_8px_30px_-12px_rgba(249,115,22,0.15)]",
    title: "Your audio, your choice",
    body: "Live transcription streams over an encrypted relay we operate and is never recorded. Switch to the on-device engine in Settings and no audio leaves your machine at all.",
  },
  {
    icon: Sparkles,
    badgeStyle:
      "border-purple-500/30 bg-gradient-to-b from-purple-500/15 to-purple-500/5 text-purple-400 shadow-[0_0_20px_rgba(168,85,247,0.2)] group-hover:border-purple-500/50 group-hover:shadow-[0_0_25px_rgba(168,85,247,0.35)]",
    hoverBorder: "hover:border-purple-500/30 hover:shadow-[0_8px_30px_-12px_rgba(168,85,247,0.15)]",
    title: "Answers with your context",
    body: "Responses are grounded in the resume, role, and job description stored on your context profile.",
  },
  {
    icon: Cpu,
    badgeStyle:
      "border-cyan-500/30 bg-gradient-to-b from-cyan-500/15 to-cyan-500/5 text-cyan-400 shadow-[0_0_20px_rgba(6,182,212,0.2)] group-hover:border-cyan-500/50 group-hover:shadow-[0_0_25px_rgba(6,182,212,0.35)]",
    hoverBorder: "hover:border-cyan-500/30 hover:shadow-[0_8px_30px_-12px_rgba(6,182,212,0.15)]",
    title: "Streaming, not batching",
    body: "Suggestions render token-by-token so you can start speaking before the model finishes.",
  },
  {
    icon: ShieldCheck,
    badgeStyle:
      "border-emerald-500/30 bg-gradient-to-b from-emerald-500/15 to-emerald-500/5 text-emerald-400 shadow-[0_0_20px_rgba(16,185,129,0.2)] group-hover:border-emerald-500/50 group-hover:shadow-[0_0_25px_rgba(16,185,129,0.35)]",
    hoverBorder: "hover:border-emerald-500/30 hover:shadow-[0_8px_30px_-12px_rgba(16,185,129,0.15)]",
    title: "Screen-capture shield",
    body: "The overlay excludes itself from screen sharing and recording on macOS and Windows.",
  },
];

export default function SignInPage() {
  return (
    <div className="mx-auto my-auto grid w-full max-w-6xl items-center gap-10 px-6 py-8 md:px-10 lg:grid-cols-[minmax(0,1.15fr)_26.5rem] lg:gap-16 xl:gap-20">
      {/* Narrative column — explains what the account is actually for. */}
      <section className="max-w-xl">
        <div className="inline-flex items-center gap-2 rounded-full border border-brand-400/25 bg-brand-400/10 px-3 py-1 text-brand-300 backdrop-blur-md">
          <span className="size-1.5 rounded-full bg-brand-400 animate-pulse" />
          <span className="font-mono text-[11px] font-semibold uppercase tracking-[0.14em]">
            Account Access
          </span>
        </div>

        <h1 className="mt-4 font-display text-[clamp(2.25rem,4.5vw,3.25rem)] leading-[1.06] font-extrabold tracking-tight text-ink">
          Your edge, ready
          <br />
          <span className="bg-gradient-to-r from-[#ffb37a] via-[#ff5500] to-[#e63900] bg-clip-text text-transparent">
            before you speak.
          </span>
        </h1>
        <p className="mt-4 text-[15px] leading-relaxed text-ink-secondary">
          Sign in to manage your plan, tune contextual assistant profiles,
          monitor credit usage, and download the desktop client for macOS & Windows.
        </p>

        <ul className="mt-8 grid gap-3.5 sm:grid-cols-2">
          {highlights.map(({ icon: Icon, badgeStyle, hoverBorder, title, body }) => (
            <li
              key={title}
              className={`group relative flex flex-col justify-between overflow-hidden rounded-2xl border border-white/[0.06] bg-white/[0.02] p-4.5 backdrop-blur-sm transition-all duration-300 hover:bg-white/[0.045] ${hoverBorder}`}
            >
              <div>
                <div
                  className={`relative mb-3.5 inline-flex size-10 items-center justify-center overflow-hidden rounded-xl border backdrop-blur-md transition-all duration-300 group-hover:scale-105 ${badgeStyle}`}
                >
                  {/* Subtle specular sheen */}
                  <span className="pointer-events-none absolute inset-x-0 top-0 h-px bg-gradient-to-r from-transparent via-white/30 to-transparent" />
                  <Icon className="size-[18px]" strokeWidth={2.2} />
                </div>
                <p className="text-[13.5px] font-semibold tracking-tight text-ink">
                  {title}
                </p>
                <p className="mt-1 text-xs leading-relaxed text-ink-tertiary">
                  {body}
                </p>
              </div>
            </li>
          ))}
        </ul>
      </section>

      {/* AuthForm reads `?next=` and `?plan=`, so it must sit behind a
          Suspense boundary or the whole route opts out of static rendering. */}
      <div className="w-full">
        <Suspense
          fallback={
            <div className="mf-panel h-[32rem] p-8">
              <div className="skeleton h-6 w-32 rounded" />
              <div className="skeleton mt-8 h-12 rounded-xl" />
              <div className="skeleton mt-4 h-12 rounded-xl" />
              <div className="skeleton mt-8 h-12 rounded-xl" />
            </div>
          }
        >
          <AuthForm />
        </Suspense>
      </div>
    </div>
  );
}
