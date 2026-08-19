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
    title: "On-device transcription",
    body: "Transcription runs on your device by default. Audio only leaves your machine if you explicitly switch to cloud transcription.",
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
    <div className="mx-auto grid w-full max-w-6xl flex-1 gap-14 px-6 pt-6 pb-20 md:px-10 lg:grid-cols-[minmax(0,1fr)_26rem] lg:items-start lg:gap-20">
      {/* Narrative column — explains what the account is actually for. */}
      <section className="max-w-xl lg:pt-8">
        <p className="mf-eyebrow">Account access</p>
        <h1 className="mt-4 font-display text-[clamp(2.2rem,5vw,3.25rem)] leading-[1.05] font-extrabold tracking-tight text-ink">
          Your edge, ready
          <br />
          <span className="text-gradient-brand">before you speak.</span>
        </h1>
        <p className="mt-5 text-[15px] leading-relaxed text-ink-secondary">
          Sign in to manage your plan, tune the context profiles the assistant
          reasons from, watch your credit usage, and grab the desktop build.
        </p>

        <ul className="mt-10 grid gap-3 sm:grid-cols-2">
          {highlights.map(({ icon: Icon, title, body }) => (
            <li
              key={title}
              className="group rounded-2xl border border-hairline-subtle bg-white/[0.02] p-4 transition-colors duration-300 hover:border-hairline hover:bg-white/[0.045]"
            >
              <span className="mb-3 inline-flex size-9 items-center justify-center rounded-xl border border-brand-400/25 bg-brand-400/10 text-brand-300 transition-transform duration-300 group-hover:scale-105">
                <Icon className="size-4" />
              </span>
              <p className="text-[13px] font-semibold text-ink">{title}</p>
              <p className="mt-1 text-xs leading-relaxed text-ink-tertiary">
                {body}
              </p>
            </li>
          ))}
        </ul>
      </section>

      {/* AuthForm reads `?next=` and `?plan=`, so it must sit behind a
          Suspense boundary or the whole route opts out of static rendering. */}
      <div className="lg:sticky lg:top-8">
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
