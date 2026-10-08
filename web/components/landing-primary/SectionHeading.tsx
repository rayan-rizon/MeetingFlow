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
        centered ? "mx-auto max-w-3xl text-center" : "max-w-2xl",
        className,
      )}
    >
      <SectionBadge className="mb-5">{badge}</SectionBadge>
      <h2 className="font-display text-[clamp(2.2rem,4.6vw,3.5rem)] leading-[1.08] font-extrabold tracking-[-0.03em] text-balance text-ink">
        {title} <span className="text-gradient-brand">{accent}</span>
      </h2>
      <p
        className={cn(
          "mt-5 max-w-[56ch] text-[16px] leading-[1.65] text-pretty text-ink-secondary md:text-[17px]",
          centered && "mx-auto",
        )}
      >
        {description}
      </p>
      {children ? <div className="mt-7">{children}</div> : null}
    </div>
  );
}
