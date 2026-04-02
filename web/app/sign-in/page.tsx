import { redirect } from "next/navigation";
import { ArrowRight, Bot, Laptop, Mic, Sparkles, Shield } from "lucide-react";
import { AuthForm } from "@/components/auth/auth-form";
import { Footer } from "@/components/landing-primary/Footer";
import { Navbar } from "@/components/landing-primary/Navbar";
import { createClient } from "@/lib/supabase/server";

export const metadata = {
  title: "Sign In — Meeting Flow",
  description: "Sign in to access your AI-powered meeting co-pilot.",
};

const BRAND = "#f6a50d";

export default async function SignInPage({
  searchParams,
}: {
  searchParams: Promise<{ next?: string }>;
}) {
  const params = await searchParams;
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();

  if (user) {
    redirect(params.next ?? "/app");
  }

  const highlights = [
    {
      icon: Mic,
      title: "Live Transcription",
      description: "Real-time speech-to-text, invisibly overlaid on any meeting.",
    },
    {
      icon: Sparkles,
      title: "AI-Powered Answers",
      description: "Context-aware responses generated for your profile in seconds.",
    },
    {
      icon: Shield,
      title: "100% Private",
      description: "Nothing is stored on our servers. Your audio never leaves your device.",
    },
    {
      icon: Laptop,
      title: "Native on macOS",
      description: "Runs natively. Screen capture shield keeps you invisible.",
    },
  ];

  return (
    <div className="min-h-screen bg-[#080808]">
      <Navbar />

      <main className="relative isolate min-h-screen overflow-hidden">
        {/* ── Background atmosphere ────────────────────────────── */}
        <div className="pointer-events-none absolute inset-0 -z-10">
          {/* Primary brand glow top-center */}
          <div
            className="absolute left-1/2 -translate-x-1/2"
            style={{
              top: "-100px",
              width: "800px",
              height: "500px",
              background: `radial-gradient(ellipse at center, ${BRAND}20 0%, transparent 68%)`,
              filter: "blur(4px)",
            }}
          />
          {/* Left ambient */}
          <div
            className="absolute"
            style={{
              top: "20%",
              left: "-10%",
              width: "500px",
              height: "500px",
              background: "radial-gradient(ellipse, rgba(99,102,241,0.06) 0%, transparent 65%)",
              filter: "blur(60px)",
            }}
          />
          {/* Dot grid */}
          <div
            className="absolute inset-0 opacity-20"
            style={{
              backgroundImage: `radial-gradient(circle at 1px 1px, ${BRAND}18 1px, transparent 0)`,
              backgroundSize: "36px 36px",
            }}
          />
        </div>

        <div className="mx-auto grid max-w-6xl gap-16 px-6 pb-24 pt-32 md:px-10 md:pt-36 lg:grid-cols-[1fr_28rem] lg:items-center">

          {/* ── Left copy column ─────────────────────────────────── */}
          <section className="max-w-xl space-y-10">
            {/* Eyebrow */}
            <div className="animate-fade-up-soft" style={{ animationDelay: "60ms" }}>
              <span
                className="inline-flex items-center gap-2 rounded-full border px-4 py-1.5 text-xs font-bold uppercase tracking-[0.22em]"
                style={{
                  color: BRAND,
                  borderColor: `${BRAND}30`,
                  background: `${BRAND}0c`,
                }}
              >
                <span className="w-1.5 h-1.5 rounded-full animate-pulse" style={{ background: BRAND }} />
                Meeting Flow
              </span>
            </div>

            {/* Heading */}
            <div className="animate-fade-up-soft space-y-4" style={{ animationDelay: "120ms" }}>
              <h1
                className="text-white"
                style={{
                  fontFamily: "var(--font-display)",
                  fontWeight: 900,
                  fontSize: "clamp(2.4rem, 5vw, 3.6rem)",
                  lineHeight: 1.04,
                  letterSpacing: "-0.035em",
                }}
              >
                Your AI edge,
                <br />
                <span
                  style={{
                    background: `linear-gradient(135deg, ${BRAND} 0%, #fbbf24 50%, #d97706 100%)`,
                    WebkitBackgroundClip: "text",
                    WebkitTextFillColor: "transparent",
                    backgroundClip: "text",
                  }}
                >
                  every meeting.
                </span>
              </h1>
              <p
                className="text-[#9ca3af] leading-relaxed"
                style={{ fontSize: "clamp(0.9rem, 1.8vw, 1.05rem)", lineHeight: 1.65 }}
              >
                Sign in to sync your automated notes, manage integrations, and keep your
                meeting insights everywhere you work.
              </p>
            </div>

            {/* Jump-back CTA pill */}
            <div className="animate-fade-up-soft" style={{ animationDelay: "180ms" }}>
              <a
                href="/app"
                className="group inline-flex items-center gap-2.5 rounded-full border px-4 py-2.5 text-sm text-slate-300 transition-all hover:text-white"
                style={{
                  borderColor: `${BRAND}25`,
                  background: `${BRAND}07`,
                }}
              >
                <span
                  className="flex h-7 w-7 items-center justify-center rounded-full transition-all duration-300 group-hover:scale-110"
                  style={{ background: `${BRAND}15`, color: BRAND }}
                >
                  <ArrowRight className="h-3.5 w-3.5 transition-transform duration-300 group-hover:translate-x-0.5" />
                </span>
                Jump right back into your workspace
              </a>
            </div>

            {/* Feature cards */}
            <div
              className="grid grid-cols-2 gap-3 animate-fade-up-soft"
              style={{ animationDelay: "240ms" }}
            >
              {highlights.map(({ icon: Icon, title, description }, index) => (
                <div
                  key={title}
                  className="group relative overflow-hidden rounded-2xl border border-white/[0.07] bg-white/[0.03] p-4 transition-all duration-500 hover:-translate-y-1 hover:border-white/[0.14] hover:bg-white/[0.06]"
                  style={{ animationDelay: `${280 + index * 80}ms` }}
                >
                  {/* Top shimmer line */}
                  <div
                    className="absolute inset-x-0 top-0 h-px opacity-0 transition-opacity duration-300 group-hover:opacity-100"
                    style={{ background: `linear-gradient(90deg, transparent, ${BRAND}60, transparent)` }}
                  />
                  <div
                    className="mb-3 inline-flex h-9 w-9 items-center justify-center rounded-xl border transition-all duration-300 group-hover:scale-110"
                    style={{
                      borderColor: `${BRAND}28`,
                      background: `${BRAND}10`,
                      color: BRAND,
                    }}
                  >
                    <Icon className="h-4 w-4" />
                  </div>
                  <p className="text-sm font-semibold text-white/90 mb-1 transition-colors duration-300 group-hover:text-white">
                    {title}
                  </p>
                  <p className="text-xs leading-relaxed text-[#6b7280] group-hover:text-[#8b8f9a] transition-colors duration-300">
                    {description}
                  </p>
                </div>
              ))}
            </div>
          </section>

          {/* ── Auth form column ──────────────────────────────────── */}
          <div className="animate-fade-up-soft" style={{ animationDelay: "160ms" }}>
            <AuthForm />
          </div>
        </div>
      </main>

      <Footer />
    </div>
  );
}
