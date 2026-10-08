import { cn } from "@/lib/utils";

/**
 * The one card used for every "small product moment" on the marketing pages:
 * an inset stage holding a single, legible vignette, then a title and one
 * sentence. Pillars, steps and extras all use it so they read as one system
 * instead of three hand-rolled card styles.
 *
 * Vignettes should show one real moment from the app at a readable size —
 * not a dashboard of tiny labels.
 */
export function ShowcaseCard({
  visual,
  title,
  body,
  eyebrow,
  className,
  stageClassName,
}: {
  visual: React.ReactNode;
  title: string;
  body: React.ReactNode;
  eyebrow?: string;
  className?: string;
  stageClassName?: string;
}) {
  return (
    <article
      className={cn(
        "group relative flex flex-col overflow-hidden rounded-[24px] border border-white/[0.06] bg-[#0a0a0c] p-2 shadow-[0_20px_50px_-30px_rgba(0,0,0,0.9),inset_0_1px_0_0_rgba(255,255,255,0.04)] transition-[translate,border-color] duration-300 hover:-translate-y-1 hover:border-white/[0.12]",
        className,
      )}
    >
      <div
        aria-hidden="true"
        className={cn(
          "relative flex h-56 items-center justify-center overflow-hidden rounded-[18px] border border-white/[0.04] bg-[#050506] px-5",
          stageClassName,
        )}
      >
        {/* Stage lighting: a warm wash that brightens on hover */}
        <div className="pointer-events-none absolute inset-0 bg-[radial-gradient(120%_90%_at_50%_0%,rgba(255,85,0,0.08),transparent_60%)]" />
        <div className="pointer-events-none absolute inset-0 bg-[radial-gradient(90%_70%_at_50%_0%,rgba(255,85,0,0.1),transparent_65%)] opacity-0 transition-opacity duration-500 group-hover:opacity-100" />
        <div className="pointer-events-none absolute inset-0 bg-lattice opacity-[0.12] [mask-image:radial-gradient(ellipse_at_center,black,transparent_75%)]" />
        <div className="relative flex w-full justify-center">{visual}</div>
      </div>

      <div className="px-4 pt-5 pb-5">
        {eyebrow ? (
          <p className="font-mono text-[11px] font-semibold tracking-[0.14em] text-brand-300 uppercase">
            {eyebrow}
          </p>
        ) : null}
        <h3
          className={cn(
            "font-display text-[19px] font-bold tracking-[-0.02em] text-ink",
            eyebrow && "mt-1.5",
          )}
        >
          {title}
        </h3>
        <p className="mt-2 text-[14.5px] leading-[1.6] text-pretty text-ink-secondary">
          {body}
        </p>
      </div>
    </article>
  );
}

/** The floating panel most vignettes sit in — a small window from the app. */
export function VignettePanel({
  children,
  className,
}: {
  children: React.ReactNode;
  className?: string;
}) {
  return (
    <div
      className={cn(
        "w-full max-w-[290px] rounded-2xl border border-white/[0.08] bg-[#0e0e11] p-3.5 shadow-[0_18px_40px_-16px_rgba(0,0,0,0.95),inset_0_1px_0_0_rgba(255,255,255,0.06)]",
        className,
      )}
    >
      {children}
    </div>
  );
}
