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
    <div className="relative hidden flex-col justify-between overflow-hidden border-r border-white/[0.06] bg-[#08080a] p-10 lg:flex">
      {/* Lighting */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0">
        <div className="absolute -top-32 -left-24 h-96 w-96 rounded-full bg-[radial-gradient(closest-side,rgba(255,85,0,0.22),transparent)]" />
        <div className="absolute inset-0 bg-lattice opacity-[0.18] [mask-image:radial-gradient(ellipse_at_top_left,black,transparent_70%)]" />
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

      {/* A live answer, as it appears in the overlay */}
      <div aria-hidden="true" className="relative my-10 space-y-2.5">
        <div className="w-[82%] rounded-2xl rounded-bl-md border border-white/[0.07] bg-white/[0.04] px-4 py-3">
          <p className="text-[11.5px] font-semibold text-sky-400">Sarah · Acme</p>
          <p className="mt-1 text-[14px] text-ink">Can you match last year&rsquo;s price?</p>
        </div>
        <div className="ml-auto w-[92%] rounded-2xl rounded-br-md border border-brand-400/30 bg-[#140c07] px-4 py-3 shadow-[0_16px_40px_-16px_rgba(255,85,0,0.5)]">
          <p className="flex items-center gap-1.5 text-[11.5px] font-semibold text-brand-300">
            <SparkleIcon className="size-3.5" />
            Suggested answer
          </p>
          <p className="mt-1 text-[14px] leading-snug text-ink">
            Point to the three seats added at no cost &mdash; per seat, it&rsquo;s
            already 12% lower.
            <span className="mf-caret ml-0.5 inline-block h-3.5 w-0.5 bg-brand-400 align-middle" />
          </p>
        </div>
        <p className="flex items-center justify-end gap-1.5 pt-1 text-[12px] text-ink-tertiary">
          <EyeOff className="size-3.5" />
          Only you can see this
        </p>
      </div>

      <ul className="relative space-y-2.5">
        {POINTS.map((point) => (
          <li key={point} className="flex items-center gap-2.5 text-[14px] text-ink-secondary">
            <span className="flex size-5 shrink-0 items-center justify-center rounded-full border border-brand-400/30 bg-brand-400/10 text-brand-300">
              <Check className="size-3" strokeWidth={3} />
            </span>
            {point}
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
      <div className="mx-auto grid w-full max-w-[1040px] overflow-hidden rounded-[28px] border border-white/[0.08] bg-[#0b0b0d]/90 shadow-[0_40px_120px_-40px_rgba(0,0,0,0.95),inset_0_1px_0_0_rgba(255,255,255,0.05)] backdrop-blur-xl lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)]">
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
