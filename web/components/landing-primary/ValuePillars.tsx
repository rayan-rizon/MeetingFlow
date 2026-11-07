import free from "@/public/images/features/free-to-start-v1.webp";
import invisible from "@/public/images/features/invisible-overlay-share-v1.webp";
import noBot from "@/public/images/features/no-bot-call-v1.webp";
import Link from "next/link";
import Image from "next/image";
import { ArrowRight } from "lucide-react";
import { SectionHeading } from "./SectionHeading";

const pillars = [
  {
    image: noBot,
    title: "No bot joins the call",
    body: "Listens to your computer’s audio. No extra participant to admit.",
  },
  {
    image: invisible,
    title: "Invisible when you share",
    body: "Your overlay stays with you. Hidden from screen shares and recordings.",
  },
  {
    image: free,
    title: "Free to start",
    body: "Try a real call for free. Stealth is included on every plan.",
  },
];

export function ValuePillars() {
  return (
    <section
      id="why"
      className="mf-seam relative isolate scroll-mt-24 border-b border-white/[0.04] bg-[#030305] bg-grain px-4.5 py-14 sm:px-6 sm:py-20 md:px-10 lg:py-28 [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-white"
    >
      {/* ── Section Atmosphere & Depth ────────────────────────────────────── */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
        {/* Soft top ambient glow linking to hero */}
        <div className="absolute top-0 left-1/2 h-[480px] w-[920px] -translate-x-1/2 -translate-y-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.06),transparent_70%)] blur-2xl" />
        {/* Subtle architectural dot lattice with radial vignette */}
        <div className="absolute inset-0 bg-lattice opacity-25 [mask-image:radial-gradient(ellipse_at_center,black_30%,transparent_75%)]" />
        {/* Delicate slate/indigo ambient depth in lower corner */}
        <div className="absolute -bottom-20 -right-20 h-[500px] w-[600px] rounded-full bg-[radial-gradient(circle,rgba(33,34,53,0.35),transparent_70%)] blur-3xl [html[data-theme=light]_&]:opacity-0" />
      </div>

      <div className="mx-auto max-w-content">
        <SectionHeading
          badge="Why Meeting Flow"
          title="Three reasons people"
          accent="switch"
          description={
            <>
              Live, private answers across your whole calendar&mdash;with no
              meeting bot, no stealth paywall, and a free plan to start.
            </>
          }
        >
          <Link
            href="#compare"
            className="group inline-flex items-center gap-2 text-sm font-semibold text-brand-300 transition-colors hover:text-brand-200 [html[data-theme=light]_&]:text-brand-600 [html[data-theme=light]_&]:hover:text-brand-700"
          >
            See the full comparison
            <ArrowRight className="size-3.5 transition-transform duration-200 group-hover:translate-x-0.5" />
          </Link>
        </SectionHeading>

        <div className="mf-cascade mt-8 grid gap-4 sm:mt-12 sm:gap-5 md:mt-14 md:grid-cols-3">
          {pillars.map(({ image, title, body }) => (
            <article
              key={title}
              className="group flex flex-col overflow-hidden rounded-[22px] border border-white/[0.08] bg-gradient-to-b from-[#0c0c10] to-[#070709] shadow-card transition-[transform,box-shadow,border-color] duration-200 ease-out hover:border-white/[0.16] hover:shadow-panel hover:-translate-y-1 active:scale-[0.98] sm:rounded-[24px] [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:shadow-[0_4px_24px_rgba(0,0,0,0.04)] [html[data-theme=light]_&]:hover:border-brand-400/30 [html[data-theme=light]_&]:hover:shadow-[0_12px_36px_-4px_rgba(255,85,0,0.12)]"
            >
              <div aria-hidden="true" className="relative aspect-[16/10] overflow-hidden border-b border-white/[0.06] bg-[#111116] sm:aspect-[3/2] [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-[#FFF7ED]">
                <Image
                  src={image}
                  alt=""
                  fill
                  sizes="(max-width: 767px) calc(100vw - 48px), (max-width: 1279px) calc((100vw - 120px) / 3), 384px"
                  loading="lazy"
                  className="object-cover transition-transform duration-500 ease-out group-hover:scale-[1.03]"
                />
              </div>
              <div className="flex flex-1 flex-col px-5 py-5 sm:px-6 sm:py-6 md:py-7">
                <h3 className="font-display text-[18px] leading-snug font-bold tracking-[-0.02em] text-ink sm:text-[19px] md:text-[21px] md:tracking-[-0.025em]">
                  {title}
                </h3>
                <p className="mt-2 text-[14px] leading-[1.6] text-pretty text-ink-secondary sm:mt-2.5 sm:text-[14.5px] md:mt-3 md:text-[15px] md:leading-[1.65]">
                  {body}
                </p>
              </div>
            </article>
          ))}
        </div>
      </div>
    </section>
  );
}
