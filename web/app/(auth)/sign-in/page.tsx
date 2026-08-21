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
    title: "Your audio, your choice",
    body: "Live transcription streams over an encrypted relay we operate and is never recorded. Switch to the on-device engine in Settings and no audio leaves your machine at all.",
  },
  {
    icon: Sparkles,
    title: "Answers with your context",
    body: "Responses are grounded in the resume, role, and job description stored on your context profile.",
  },
  {
    icon: Cpu,
    title: "Streaming, not batching",
    body: "Suggestions render token-by-token so you can start speaking before the model finishes.",
  },
  {
    icon: ShieldCheck,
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
          <span className="bg-gradient-to-r from-brand-300 via-brand-400 to-amber-200 bg-clip-text text-transparent">
            before you speak.
          </span>
        </h1>
        <p className="mt-4 text-[15px] leading-relaxed text-ink-secondary">
          Sign in to manage your plan, tune contextual assistant profiles,
          monitor credit usage, and download the desktop client for macOS & Windows.
        </p>

        <ul className="mt-8 grid gap-3.5 sm:grid-cols-2">
          {highlights.map(({ icon: Icon, title, body }) => (
            <li
              key={title}
              className="group relative flex flex-col justify-between rounded-2xl border border-white/[0.06] bg-white/[0.02] p-4.5 backdrop-blur-sm transition-all duration-300 hover:border-brand-400/35 hover:bg-white/[0.045] hover:shadow-[0_8px_30px_-12px_rgba(255,194,0,0.15)]"
            >
              <div>
                <span className="mb-3 inline-flex size-9 items-center justify-center rounded-xl border border-brand-400/25 bg-brand-400/10 text-brand-300 shadow-[0_0_12px_rgba(255,194,0,0.12)] transition-all duration-300 group-hover:scale-105 group-hover:bg-brand-400/20 group-hover:text-brand-200">
                  <Icon className="size-4" />
                </span>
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

        <div className="mt-8 flex flex-wrap items-center gap-6 border-t border-hairline-subtle/80 pt-6 text-xs text-ink-tertiary">
          <div className="flex items-center gap-2">
            <span className="size-1.5 rounded-full bg-ok shadow-[0_0_8px_rgba(52,211,153,0.4)]" />
            <span>On-device mode available</span>
          </div>
          <div className="flex items-center gap-2">
            <span className="size-1.5 rounded-full bg-brand-400 shadow-[0_0_8px_rgba(255,194,0,0.4)]" />
            <span>Zero audio retention</span>
          </div>
        </div>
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
