import { cn } from "@/lib/utils";
import { SectionBadge } from "./SectionBadge";

/**
 * The one heading every landing section uses: badge, a sentence-case title
 * whose closing phrase carries the brand gradient, and a short description.
 *
 * Sections used to each hand-roll this, which left them drifting apart —
 * two type sizes, three heading colours, mixed badge spacing and a mix of
 * left- and centre-aligned headers. Keeping it in one place keeps them
 * identical, and the `.mf-enter` hook is what LandingScrollReveal animates.
 *
 * `children` renders under the description (a link or action), inside the
 * animated block so it enters with the rest.
 */
export function SectionHeading({
  badge,
  title,
  accent,
  description,
  align = "center",
  className,
  children,
}: {
  badge: string;
  title: string;
  accent: string;
  description: React.ReactNode;
  align?: "center" | "left";
  className?: string;
  children?: React.ReactNode;
}) {
  const centered = align === "center";

  return (
    <div
      className={cn(
        "mf-enter",
        centered
          ? "mx-auto max-w-3xl text-center"
          : "mx-auto max-w-2xl text-center lg:mx-0 lg:text-left",
        className,
      )}
    >
      <div
        className={cn(
          "mb-4 sm:mb-5",
          centered ? "flex justify-center" : "flex justify-center lg:justify-start",
        )}
      >
        <SectionBadge>{badge}</SectionBadge>
      </div>
      <h2 className="font-display text-[clamp(2.35rem,6.8vw,3.6rem)] leading-[1.08] font-extrabold tracking-[-0.03em] text-balance text-ink">
        {title} <span className="text-gradient-brand">{accent}</span>
      </h2>
      <p
        className={cn(
          "mt-3.5 sm:mt-5 max-w-[56ch] text-[15px] sm:text-[16px] leading-[1.65] text-pretty text-ink-secondary md:text-[17px]",
          centered ? "mx-auto" : "mx-auto lg:mx-0",
        )}
      >
        {description}
      </p>
      {children ? (
        <div className={cn("mt-5 sm:mt-7", centered ? "" : "flex justify-center lg:justify-start")}>
          {children}
        </div>
      ) : null}
    </div>
  );
}
