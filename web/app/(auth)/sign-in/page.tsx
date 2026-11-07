import type { Metadata } from "next";
import Image from "next/image";
import { Suspense } from "react";
import { Check, EyeOff } from "lucide-react";
import { AuthForm } from "@/components/auth/auth-form";
import { SparkleIcon } from "@/components/ui/sparkle-icon";
import { connection } from "next/server";
import { securityEnv } from "@/lib/cloudflare/security";

export const metadata: Metadata = {
  title: "Sign in",
  description:
    "Sign in to Meeting Flow to manage your subscription, usage, and desktop downloads.",
  robots: { index: false, follow: false },
};

const POINTS = [
  "No bot ever joins your meetings",
  "Hidden from screen share on every plan",
  "Free plan included, no card required",
];

/**
 * The left half of the sign-in panel: one picture of what the account is for
 * (a live answer in the private overlay) and three facts. It stays short on
 * purpose — the visitor came here to sign in, not to be sold to again.
 */
function BrandPanel() {
  return (
    <div className="relative hidden flex-col justify-between overflow-hidden border-r border-white/[0.07] bg-gradient-to-b from-[#0a0a0d] via-[#08080a] to-[#050507] p-10 lg:flex [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-[#FFF7ED] [html[data-theme=light]_&]:bg-none">
      {/* Liquid ambient caustics */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 overflow-hidden">
        <div className="absolute -top-28 -left-20 h-96 w-96 rounded-full bg-[radial-gradient(circle_at_center,rgba(255,115,40,0.12),transparent_70%)] blur-2xl" />
        <div className="absolute top-1/2 left-1/2 -translate-x-1/3 -translate-y-1/2 h-80 w-80 rounded-full bg-[radial-gradient(circle_at_center,rgba(255,85,0,0.05),transparent_70%)] blur-3xl" />
        <div className="absolute inset-0 bg-lattice opacity-[0.14] [mask-image:radial-gradient(ellipse_at_top_left,black,transparent_75%)]" />
      </div>

      <div className="relative">
        <Image src="/logo.svg" alt="" width={40} height={40} unoptimized className="size-10" />
        <h2 className="mt-8 font-display text-[32px] leading-[1.1] font-extrabold tracking-[-0.03em] text-balance text-ink">
          Real-time answers,{" "}
          <span className="text-gradient-brand">invisible to the call.</span>
        </h2>
        <p className="mt-3 max-w-[38ch] text-[14.5px] leading-relaxed text-ink-secondary">
          Your account holds your plan, credits and downloads. Everything else
          happens in the desktop app.
        </p>
      </div>

      {/* A live answer, as it appears in the private stealth overlay */}
      <div aria-hidden="true" className="relative my-9 space-y-3">
        {/* Subtle warm liquid caustic halo */}
        <div className="pointer-events-none absolute -right-6 top-1/2 h-44 w-60 -translate-y-1/2 rounded-full bg-brand-400/[0.06] blur-3xl" />

        {/* Speaker bubble (Sarah · Acme) - Frosted Liquid Capsule */}
        <div className="group/bubble relative w-[84%] overflow-hidden rounded-[20px] rounded-bl-md border border-white/[0.09] bg-gradient-to-b from-white/[0.07] via-white/[0.025] to-transparent p-4 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.16),0_8px_24px_-4px_rgba(0,0,0,0.5)] backdrop-blur-2xl transition-transform duration-300 ease-out hover:-translate-y-0.5 [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:shadow-panel">
          {/* Top specular hairline reflection */}
          <span
            aria-hidden="true"
            className="pointer-events-none absolute inset-x-0 top-0 h-px bg-gradient-to-r from-transparent via-white/[0.22] to-transparent"
          />
          {/* Liquid inner sheen */}
          <span
            aria-hidden="true"
            className="pointer-events-none absolute inset-0 bg-gradient-to-br from-white/[0.04] via-transparent to-transparent opacity-70"
          />
          <div className="relative flex items-center gap-1.5">
            <span className="size-1.5 rounded-full bg-sky-400/80 shadow-[0_0_6px_rgba(56,189,248,0.7)]" />
            <p className="text-[11.5px] font-semibold tracking-wide text-ink-secondary">
              Sarah <span className="text-ink-faint">·</span> Acme
            </p>
          </div>
          <p className="relative mt-1.5 text-[14px] leading-snug text-ink">
            Can you match last year&rsquo;s price?
          </p>
        </div>

        {/* AI Suggested Answer Bubble - Refined Liquid Glass with Specular Rim */}
        <div className="group/ai relative ml-auto w-[94%] overflow-hidden rounded-[20px] rounded-br-md border border-white/[0.13] bg-gradient-to-b from-white/[0.1] via-white/[0.035] to-brand-500/[0.025] p-4 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.24),inset_0_-1px_0_0_rgba(0,0,0,0.35),0_16px_36px_-8px_rgba(0,0,0,0.65)] backdrop-blur-2xl transition-transform duration-300 ease-out hover:-translate-y-0.5 [html[data-theme=light]_&]:border-brand-400/25 [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:shadow-pop">
          {/* Directional top specular hairline reflection (pure white/champagne gleam, not a colored stroke) */}
          <span
            aria-hidden="true"
            className="pointer-events-none absolute inset-x-0 top-0 h-px bg-gradient-to-r from-transparent via-white/[0.35] to-transparent"
          />
          {/* Subtle liquid glass angle highlight */}
          <span
            aria-hidden="true"
            className="pointer-events-none absolute inset-0 bg-gradient-to-br from-white/[0.06] via-transparent to-transparent opacity-80"
          />

          <div className="relative flex items-center justify-between gap-2">
            <p className="flex items-center gap-1.5 text-[11.5px] font-semibold tracking-wide text-brand-300">
              <SparkleIcon className="size-3.5 text-brand-300 drop-shadow-[0_0_6px_rgba(255,140,66,0.5)]" />
              Suggested answer
            </p>
            {/* Subtle live indicator */}
            <span className="flex items-center gap-1 text-[10.5px] font-medium text-ink-faint">
              <span className="size-1 rounded-full bg-emerald-400/90 animate-pulse" />
              Live
            </span>
          </div>

          <p className="relative mt-1.5 text-[14px] leading-relaxed text-ink">
            Point to the three seats added at no cost &mdash; per seat, it&rsquo;s
            already 12% lower.
            <span className="mf-caret ml-1 inline-block h-3.5 w-0.5 rounded-full bg-brand-400/90 align-middle shadow-[0_0_6px_#ff5500]" />
          </p>
        </div>

        {/* Private view chip */}
        <div className="flex justify-end pt-0.5">
          <span className="inline-flex items-center gap-1.5 rounded-full border border-white/[0.08] bg-white/[0.03] px-3 py-1 text-[11px] font-medium text-ink-tertiary shadow-[inset_0_1px_0_0_rgba(255,255,255,0.06),0_2px_8px_rgba(0,0,0,0.3)] backdrop-blur-md [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-black/[0.03] [html[data-theme=light]_&]:shadow-none">
            <EyeOff className="size-3 text-ink-secondary" />
            Only you can see this
          </span>
        </div>
      </div>

      {/* Feature bullet list with liquid droplet check indicators */}
      <ul className="relative space-y-2.5">
        {POINTS.map((point) => (
          <li key={point} className="flex items-center gap-3 text-[14px] text-ink-secondary">
            <span className="flex size-5 shrink-0 items-center justify-center rounded-full border border-white/[0.12] bg-gradient-to-b from-white/[0.08] to-white/[0.02] text-brand-400 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.18),0_2px_8px_rgba(0,0,0,0.4)] backdrop-blur-md [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-brand-50 [html[data-theme=light]_&]:shadow-none">
              <Check className="size-3" strokeWidth={2.5} />
            </span>
            <span>{point}</span>
          </li>
        ))}
      </ul>
    </div>
  );
}

function FormSkeleton() {
  return (
    <div aria-hidden="true">
      <div className="skeleton h-8 w-48 rounded-lg" />
      <div className="skeleton mt-3 h-4 w-64 rounded" />
      <div className="skeleton mt-6 h-11 rounded-xl" />
      <div className="skeleton mt-5 h-12 rounded-xl" />
      <div className="skeleton mt-8 h-12 rounded-xl" />
      <div className="skeleton mt-4 h-12 rounded-xl" />
      <div className="skeleton mt-5 h-12 rounded-xl" />
    </div>
  );
}

export default async function SignInPage() {
  await connection();
  const turnstileSiteKey = securityEnv().TURNSTILE_SITE_KEY;
  return (
    <div className="flex flex-1 items-center px-4 py-6 sm:px-6 md:py-10">
      <div className="mx-auto grid w-full max-w-[1040px] overflow-hidden rounded-[28px] border border-white/[0.08] bg-[#0b0b0d]/90 shadow-[0_40px_120px_-40px_rgba(0,0,0,0.95),inset_0_1px_0_0_rgba(255,255,255,0.05)] backdrop-blur-xl lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)] [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:shadow-pop">
        <BrandPanel />

        <div className="flex items-center px-6 py-9 sm:px-10 sm:py-11 lg:px-12">
          <div className="mx-auto w-full max-w-[400px]">
            <Suspense fallback={<FormSkeleton />}>
              <AuthForm turnstileSiteKey={turnstileSiteKey} />
            </Suspense>
          </div>
        </div>
      </div>
    </div>
  );
}
