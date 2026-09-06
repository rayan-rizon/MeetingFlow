import type { ReactNode } from "react";

/**
 * Shared shell for the long-form pages (privacy, terms, security). Keeps one
 * measure, one heading rhythm and one link treatment across all of them.
 */
export function DocPage({
  eyebrow,
  title,
  intro,
  updated,
  toc,
  children,
}: {
  eyebrow: string;
  title: string;
  intro: string;
  updated: string;
  toc?: { id: string; label: string }[];
  children: ReactNode;
}) {
  return (
    <>
      <header className="relative isolate overflow-hidden px-6 pt-32 pb-14 md:px-10">
        <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
          <div className="absolute -top-56 left-1/2 h-[420px] w-[820px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(255_85_0/0.1),transparent_68%)]" />
          <div className="absolute inset-0 bg-lattice opacity-60" />
        </div>

        <div className="mx-auto max-w-content">
          <div className="grid gap-12 lg:grid-cols-[minmax(0,1fr)_220px]">
            <div className="max-w-3xl">
              <p className="mf-eyebrow">{eyebrow}</p>
              <h1 className="mt-4 font-display text-[clamp(2rem,5vw,3rem)] leading-[1.08] font-extrabold tracking-tight text-ink">
                {title}
              </h1>
              <p className="mt-5 text-[15px] leading-relaxed text-ink-secondary">
                {intro}
              </p>
              <p className="mt-6 font-mono text-[11px] uppercase tracking-[0.14em] text-ink-faint">
                Last updated {updated}
              </p>
            </div>
          </div>
        </div>
      </header>

      <div className="mx-auto max-w-content px-6 pb-24 md:px-10">
        <div className="grid gap-12 lg:grid-cols-[minmax(0,1fr)_220px] lg:items-start">
          <article
            className={[
              "max-w-3xl",
              // Typographic rules for the document body — set once here rather
              // than repeated on every heading and paragraph downstream.
              "[&_h2]:mt-12 [&_h2]:scroll-mt-28 [&_h2]:font-display [&_h2]:text-xl [&_h2]:font-bold [&_h2]:text-ink",
              "[&_h3]:mt-8 [&_h3]:font-display [&_h3]:text-[15px] [&_h3]:font-bold [&_h3]:text-ink",
              "[&_p]:mt-4 [&_p]:text-[14px] [&_p]:leading-[1.75] [&_p]:text-ink-secondary",
              "[&_ul]:mt-4 [&_ul]:space-y-2.5 [&_ul]:pl-1",
              "[&_li]:relative [&_li]:pl-5 [&_li]:text-[14px] [&_li]:leading-[1.7] [&_li]:text-ink-secondary",
              "[&_li]:before:absolute [&_li]:before:left-0 [&_li]:before:top-[0.65em] [&_li]:before:size-1 [&_li]:before:rounded-full [&_li]:before:bg-brand-400/70",
              "[&_a]:text-brand-300 [&_a]:underline [&_a]:decoration-brand-400/40 [&_a]:underline-offset-4 hover:[&_a]:decoration-brand-300",
              "[&_strong]:font-semibold [&_strong]:text-ink",
              "[&_code]:rounded [&_code]:bg-white/[0.06] [&_code]:px-1.5 [&_code]:py-0.5 [&_code]:font-mono [&_code]:text-[12px] [&_code]:text-ink",
            ].join(" ")}
          >
            {children}
          </article>

          {toc && toc.length > 0 ? (
            <nav
              aria-label="On this page"
              className="hidden lg:sticky lg:top-28 lg:block"
            >
              <p className="mf-eyebrow mb-4">On this page</p>
              <ul className="space-y-2.5 border-l border-hairline-subtle pl-4">
                {toc.map((item) => (
                  <li key={item.id}>
                    <a
                      href={`#${item.id}`}
                      className="text-[13px] text-ink-tertiary transition-colors hover:text-brand-300"
                    >
                      {item.label}
                    </a>
                  </li>
                ))}
              </ul>
            </nav>
          ) : null}
        </div>
      </div>
    </>
  );
}
