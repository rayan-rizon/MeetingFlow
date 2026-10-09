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
      className="mf-seam relative isolate scroll-mt-24 border-b border-white/[0.035] bg-[#000000] px-6 py-24 md:px-10 lg:py-28"
    >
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
            className="group inline-flex items-center gap-2 text-sm font-semibold text-brand-300 transition-colors hover:text-brand-200"
          >
            See the full comparison
            <ArrowRight className="size-3.5 transition-transform duration-200 group-hover:translate-x-0.5" />
          </Link>
        </SectionHeading>

        <div className="mf-cascade mt-14 grid gap-5 md:grid-cols-3">
          {pillars.map(({ image, title, body }) => (
            <article
              key={title}
              className="flex flex-col overflow-hidden rounded-[24px] border border-white/[0.07] bg-[#090909]"
            >
              <div aria-hidden="true" className="relative aspect-[3/2] overflow-hidden border-b border-white/[0.05] bg-[#121212]">
                <Image
                  src={image}
                  alt=""
                  fill
                  sizes="(max-width: 767px) calc(100vw - 48px), (max-width: 1279px) calc((100vw - 120px) / 3), 384px"
                  loading="lazy"
                  className="object-cover"
                />
              </div>
              <div className="flex flex-1 flex-col px-6 py-7">
                <h3 className="font-display text-[21px] leading-snug font-bold tracking-[-0.025em] text-ink">
                  {title}
                </h3>
                <p className="mt-3 text-[15px] leading-[1.65] text-pretty text-ink-secondary">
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
