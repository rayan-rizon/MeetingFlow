import Link from "next/link";
import { ArrowRight, ArrowUpRight, Check, ShieldCheck } from "lucide-react";
import { HeroActions, HeroShell, StatusMark } from "@/components/seo/compare-parts";
import { RivalLogo } from "@/components/seo/rival-logo";
import { Breadcrumbs, SeamSection } from "@/components/seo/sections";
import type { CompareFacts } from "@/lib/compare-pages";
import { cheapestHidden, type PlanLine } from "@/lib/compare-pages";
import type { Crumb } from "@/lib/seo";
import { COMPARE_REVIEWED_LABEL } from "@/lib/seo-pages";
import { cn } from "@/lib/utils";

/**
 * Sections of the /compare hub. Server components only, so every figure and
 * every answer is in the initial HTML.
 *
 * One rule keeps the page readable: the side-by-side table is the only table.
 * Every other section has its own shape (a chart, a picker, an accordion, a
 * short text row), so the page never turns into a stack of identical lists.
 *
 * Colour carries one meaning: brand orange marks Meeting Flow, everything else
 * is neutral. Borders and fills use the `ink` token at low opacity so they
 * follow the light and dark themes without per-theme overrides.
 */

export type HubRow = {
  name: string;
  /** Detail page, absent for Meeting Flow itself. */
  href?: string;
  facts: CompareFacts;
  plans: PlanLine[];
};

const SECTION = "py-14 sm:py-16 lg:py-20";
/** Dark: a faint lifted fill. Light: a white sheet with a real edge and shadow (see .hub-surface). */
const PANEL = "hub-surface rounded-[22px]";
/** A second background in light mode so neighbouring sections stop blending together. */
const BAND = "[html[data-theme=light]_&]:bg-[#FFFCF8]";

export function money(value: number): string {
  return `$${Number.isInteger(value) ? value : value.toFixed(2)}`;
}

function SectionHead({ title, children }: { title: string; children?: React.ReactNode }) {
  return (
    <div className="hub-rise max-w-2xl">
      <h2 className="font-display text-[clamp(1.75rem,4vw,2.5rem)] leading-[1.1] font-extrabold tracking-[-0.03em] text-balance text-ink">
        {title}
      </h2>
      {children ? <p className="mt-3 text-[15px] leading-relaxed text-ink-secondary sm:text-base">{children}</p> : null}
    </div>
  );
}

/* -------------------------------------------------------------------------- */
/* Hero                                                                        */
/* -------------------------------------------------------------------------- */

export function HubHero({ crumbs, rows }: { crumbs: Crumb[]; rows: HubRow[] }) {
  return (
    <HeroShell>
      <div className="grid gap-10 lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)] lg:items-center lg:gap-14">
        <div>
          <Breadcrumbs crumbs={crumbs} align="left" />
          <h1 data-enter style={{ "--d": 0 } as React.CSSProperties} className="font-display text-[clamp(2.2rem,4vw,3.3rem)] leading-[1.05] font-extrabold tracking-[-0.045em] text-balance text-ink">
            AI interview assistant alternatives, compared
          </h1>
          <p data-enter style={{ "--d": 1 } as React.CSSProperties} className="mt-5 max-w-[30rem] text-[clamp(1rem,1.5vw,1.15rem)] leading-relaxed text-pretty text-ink-secondary">
            Meeting Flow vs Cluely, Final Round AI, Interview Coder, Interview Copilot and Parakeet AI.
          </p>
          <div data-enter style={{ "--d": 2 } as React.CSSProperties}>
            <HeroActions />
          </div>
          <p data-enter style={{ "--d": 3 } as React.CSSProperties} className="mt-6 flex items-start gap-2 text-[13px] leading-snug text-ink-tertiary">
            <ShieldCheck className="mt-px size-4 shrink-0 text-ink-secondary" aria-hidden="true" />
            We make Meeting Flow. Rival facts checked {COMPARE_REVIEWED_LABEL}.
          </p>
        </div>
        <OverlayChart rows={rows} />
      </div>
    </HeroShell>
  );
}

/** "Final Round AI" becomes "Final Round" so six columns fit a phone. */
function shortName(name: string): string {
  return name.replace(/ AI$/, "");
}

/** What it costs to get the overlay hidden from screen share: the one fact that splits this market. */
function OverlayChart({ rows }: { rows: HubRow[] }) {
  const entries = rows
    .map((row, index) => ({ row, us: index === 0, hidden: cheapestHidden(row.plans) }))
    .sort((a, b) => (a.hidden?.monthly ?? Infinity) - (b.hidden?.monthly ?? Infinity));
  const max = Math.max(1, ...entries.map((entry) => entry.hidden?.monthly ?? 0));

  return (
    <figure data-enter style={{ "--d": 2 } as React.CSSProperties} className={cn(PANEL, "p-5 sm:p-7")}>
      <figcaption>
        <h2 className="font-display text-[clamp(1.15rem,2vw,1.4rem)] leading-snug font-bold tracking-[-0.02em] text-balance text-ink">
          Cheapest plan with a hidden overlay
        </h2>
        <p className="mt-1.5 text-[13px] leading-snug text-ink-tertiary">
          Per month, as listed. Yearly rate where that is lowest.
        </p>
      </figcaption>
      <ol className="mt-7 grid grid-cols-6 gap-2 sm:gap-4">
        {entries.map(({ row, us, hidden }, index) => {
          const height = hidden ? (hidden.monthly / max) * 78 : 14;
          return (
            <li key={row.name} className="flex min-w-0 flex-col">
              <div className="flex h-52 flex-col items-center justify-end">
                <p
                  style={{ "--i": index } as React.CSSProperties}
                  className={cn(
                    "hub-label mb-2 font-display text-[13px] leading-none font-extrabold tracking-[-0.04em] tabular-nums sm:text-[18px]",
                    us ? "text-brand-300" : hidden ? "text-ink" : "text-ink-tertiary",
                  )}
                >
                  {hidden ? money(hidden.monthly) : "n/a"}
                </p>
                <div
                  style={{ height: hidden && hidden.monthly === 0 ? 3 : `${height}%`, "--i": index } as React.CSSProperties}
                  className={cn(
                    "hub-col w-full rounded-t-lg",
                    us
                      ? "bg-gradient-to-t from-brand-500 to-brand-300 shadow-[0_0_18px_rgba(255,85,0,0.45)]"
                      : hidden
                        ? "bg-ink/25"
                        : "border border-dashed border-ink/25",
                  )}
                />
              </div>
              <p
                className={cn(
                  "flex flex-col items-center gap-1.5 border-t border-ink/15 pt-2.5 text-center text-[11px] leading-tight font-semibold text-balance sm:text-[13px]",
                  us ? "text-ink" : "text-ink-secondary",
                )}
              >
                <RivalLogo name={row.name} size={22} />
                {shortName(row.name)}
              </p>
            </li>
          );
        })}
      </ol>
      {entries.some((entry) => !entry.hidden) ? (
        <p className="mt-5 text-[12px] leading-snug text-ink-tertiary">n/a: the vendor doesn&rsquo;t say which plans hide it.</p>
      ) : null}
    </figure>
  );
}

/* -------------------------------------------------------------------------- */
/* Find your match                                                             */
/* -------------------------------------------------------------------------- */

export type MatchPick = { name: string; href: string; why: string; figure?: string; us?: boolean };
export type Need = {
  label: string;
  /** One plain sentence: the answer for someone who picked this. */
  answer: string;
  picks: MatchPick[];
  footnote?: string;
};

const RAIL_LABEL =
  "flex h-12 cursor-pointer items-center rounded-xl px-4 text-[14.5px] font-semibold whitespace-nowrap text-ink-secondary transition-[color,background-color,transform] duration-150 ease-out select-none peer-checked:text-ink peer-focus-visible:outline-2 peer-focus-visible:-outline-offset-2 peer-focus-visible:outline-brand-400 active:scale-[0.98] max-lg:peer-checked:bg-brand-400/[0.14] lg:text-[15px] lg:whitespace-normal [@media(hover:hover)]:hover:text-ink";

export function FindYourMatch({ needs }: { needs: Need[] }) {
  return (
    <SeamSection id="match" className={SECTION}>
      <SectionHead title="Find the right AI interview assistant">What matters most to you?</SectionHead>
      <div className={cn(PANEL, "hub-picker hub-rise mt-8 overflow-hidden lg:mt-10 lg:grid lg:grid-cols-[18rem_minmax(0,1fr)]")}>
        <fieldset className="min-w-0 border-ink/10 max-lg:border-b lg:border-r">
          <legend className="sr-only">What matters most to you</legend>
          <div className="relative flex gap-1 overflow-x-auto p-2 [scrollbar-width:none] lg:flex-col lg:gap-0 lg:overflow-visible lg:p-3">
            <span
              aria-hidden="true"
              className="hub-slider pointer-events-none absolute top-3 right-3 left-3 hidden h-12 rounded-xl bg-brand-400/[0.12] shadow-[inset_0_0_0_1px_rgba(255,85,0,0.4)] lg:block"
            />
            {needs.map((need, index) => (
              <div key={need.label} className="relative shrink-0 lg:shrink">
                <input
                  id={`hub-need-${index}`}
                  type="radio"
                  name="hub-need"
                  defaultChecked={index === 0}
                  className="peer sr-only"
                />
                <label htmlFor={`hub-need-${index}`} className={RAIL_LABEL}>
                  {need.label}
                </label>
              </div>
            ))}
          </div>
        </fieldset>

        <div className="hub-stack min-w-0 p-6 sm:p-8 lg:p-10">
          {needs.map((need, index) => (
            <div key={need.label} id={`hub-panel-${index}`} className="hub-panel" role="group" aria-label={need.label}>
              <p data-stagger style={{ "--r": 0 } as React.CSSProperties} className="max-w-[30ch] font-display text-[clamp(1.35rem,2.4vw,1.9rem)] leading-[1.18] font-extrabold tracking-[-0.03em] text-balance text-ink">
                {need.answer}
              </p>
              <ol className="mt-6 space-y-1.5">
                {need.picks.map((pick, rank) => (
                  <li key={pick.name} data-stagger style={{ "--r": rank + 1 } as React.CSSProperties}>
                    <PickRow pick={pick} lead={rank === 0} />
                  </li>
                ))}
              </ol>
              <div
                data-stagger
                style={{ "--r": need.picks.length + 1 } as React.CSSProperties}
                className="mt-5 flex flex-wrap items-center justify-between gap-x-6 gap-y-2"
              >
                {need.footnote ? <p className="max-w-[44ch] text-[13px] leading-relaxed text-ink-tertiary">{need.footnote}</p> : <span />}
                <Link
                  href="/download"
                  className="group/try inline-flex min-h-11 items-center gap-1.5 text-[14px] font-semibold text-brand-300 transition-transform duration-150 ease-out active:scale-[0.97]"
                >
                  Try Meeting Flow free
                  <ArrowRight
                    className="size-4 transition-transform duration-150 ease-out group-hover/try:translate-x-0.5"
                    aria-hidden="true"
                  />
                </Link>
              </div>
            </div>
          ))}
        </div>
      </div>
    </SeamSection>
  );
}

function PickRow({ pick, lead }: { pick: MatchPick; lead: boolean }) {
  return (
    <Link
      href={pick.href}
      className={cn(
        "group/pick flex items-center gap-4 rounded-2xl px-4 transition-[background-color,transform] duration-150 ease-out active:scale-[0.99]",
        lead ? "min-h-[4.75rem] py-4" : "min-h-16 py-3",
        pick.us
          ? "bg-brand-400/[0.09] [@media(hover:hover)]:hover:bg-brand-400/[0.14]"
          : lead
            ? "bg-ink/[0.05] [@media(hover:hover)]:hover:bg-ink/[0.08]"
            : "[@media(hover:hover)]:hover:bg-ink/[0.05]",
      )}
    >
      <RivalLogo name={pick.name} size={lead ? 36 : 28} />
      <span className="min-w-0 flex-1">
        <span
          className={cn(
            "block font-display leading-tight font-bold tracking-[-0.02em] text-ink",
            lead ? "text-[19px]" : "text-[16px]",
          )}
        >
          {pick.name}
        </span>
        <span className="mt-0.5 block text-[13.5px] leading-snug text-ink-secondary">{pick.why}</span>
      </span>
      <span className="flex shrink-0 items-center gap-2.5">
        {pick.figure ? (
          <span className={cn("font-display font-bold tabular-nums text-ink", lead ? "text-[17px]" : "text-[14.5px]")}>
            {pick.figure}
          </span>
        ) : null}
        <ArrowUpRight
          className="size-4 text-ink-tertiary transition-[color,transform] duration-150 ease-out group-hover/pick:-translate-y-px group-hover/pick:translate-x-px group-hover/pick:text-brand-300"
          aria-hidden="true"
        />
      </span>
    </Link>
  );
}

/* -------------------------------------------------------------------------- */
/* Side by side: the one table                                                 */
/* -------------------------------------------------------------------------- */

const COUNT_WORD = ["No", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine"];

const CELL =
  "block py-1 text-[14px] leading-snug before:content-[attr(data-label)] before:text-[12.5px] before:text-ink-tertiary max-lg:grid max-lg:grid-cols-[7.25rem_minmax(0,1fr)] max-lg:gap-3 lg:table-cell lg:px-4 lg:py-5 lg:before:hidden";

export function SideBySide({ rows }: { rows: HubRow[] }) {
  const count = COUNT_WORD[rows.length] ?? String(rows.length);
  return (
    <SeamSection id="matrix" glow="left" className={cn(SECTION, BAND)}>
      <SectionHead title={`${count} AI interview assistants side by side`} />
      <div className={cn(PANEL, "hub-rise mt-8 overflow-hidden lg:mt-10")}>
        <table className="block w-full border-collapse text-left lg:table">
          <caption className="sr-only">
            Meeting Flow and {rows.length - 1} alternatives: starting price, free plan, hidden overlay and platforms
          </caption>
          <thead className="hidden lg:table-header-group">
            <tr className="border-b border-ink/[0.12] text-[13px] font-semibold text-ink-tertiary">
              <th scope="col" className="w-[21%] px-4 py-3.5">Product</th>
              <th scope="col" className="w-[14%] px-4 py-3.5">Starts at</th>
              <th scope="col" className="w-[23%] px-4 py-3.5">Free plan</th>
              <th scope="col" className="w-[20%] px-4 py-3.5">Overlay hidden from screen share</th>
              <th scope="col" className="w-[14%] px-4 py-3.5">Runs on</th>
              <th scope="col" className="w-[8%] px-4 py-3.5"><span className="sr-only">Comparison</span></th>
            </tr>
          </thead>
          <tbody className="block lg:table-row-group">
            {rows.map((row, index) => {
              const us = index === 0;
              return (
                <tr
                  key={row.name}
                  style={{ "--i": index } as React.CSSProperties}
                  className={cn(
                    "hub-fade",
                    "block border-b border-ink/[0.08] px-5 py-5 align-top transition-colors duration-150 last:border-b-0 lg:table-row lg:p-0 [@media(hover:hover)]:hover:bg-ink/[0.03]",
                    us && "bg-brand-400/[0.07] shadow-[inset_2px_0_0_0_#ff5500]",
                  )}
                >
                  <th scope="row" className="block pb-2 text-left lg:table-cell lg:px-4 lg:py-5">
                    <span className="flex items-center gap-2.5 font-display text-[17px] leading-tight font-bold tracking-[-0.015em] text-ink">
                      <RivalLogo name={row.name} size={24} />
                      {row.name}
                    </span>
                    <span className="mt-0.5 block text-[12.5px] leading-snug font-normal text-ink-tertiary">{row.facts.builtFor}</span>
                  </th>
                  <td data-label="Starts at" className={cn(CELL, us ? "font-semibold text-ink" : "text-ink-secondary")}>
                    <span>{row.facts.from}</span>
                  </td>
                  <td data-label="Free plan" className={cn(CELL, us ? "text-ink" : "text-ink-secondary")}>
                    <span>{row.facts.free}</span>
                  </td>
                  <td data-label="Overlay hidden" className={cn(CELL, us ? "text-ink" : "text-ink-secondary")}>
                    <span className="flex gap-2">
                      <StatusMark state={row.facts.stealthState} />
                      <span>{row.facts.stealth}</span>
                    </span>
                  </td>
                  <td data-label="Runs on" className={cn(CELL, us ? "text-ink" : "text-ink-secondary")}>
                    <span>{row.facts.platforms}</span>
                  </td>
                  <td className="block pt-2 lg:table-cell lg:px-4 lg:py-5 lg:text-right">
                    {row.href ? (
                      <Link
                        href={row.href}
                        aria-label={`Meeting Flow vs ${row.name}`}
                        className="group/cmp inline-flex min-h-11 items-center gap-1.5 text-[14px] font-semibold text-brand-300 transition-transform duration-150 ease-out active:scale-[0.97]"
                      >
                        Compare
                        <ArrowRight
                          className="size-4 transition-transform duration-150 ease-out group-hover/cmp:translate-x-0.5"
                          aria-hidden="true"
                        />
                      </Link>
                    ) : null}
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
    </SeamSection>
  );
}

/* -------------------------------------------------------------------------- */
/* Rival by rival                                                              */
/* -------------------------------------------------------------------------- */

export type Verdict = { name: string; href: string; builtFor: string; from: string; them: string[]; us: string[] };

/**
 * One tab per rival, one two-sided panel: when to pick them on the left, when
 * to pick Meeting Flow on the right. Radios drive the tabs, like the picker, so
 * the underline slides and the panels cross-fade with no script.
 */
export function RivalByRival({ verdicts }: { verdicts: Verdict[] }) {
  const count = verdicts.length;
  return (
    <SeamSection id="who-wins" className={SECTION}>
      <SectionHead title="Meeting Flow vs each alternative" />
      <div className="hub-tabs hub-rise mt-8 lg:mt-10">
        <fieldset className="min-w-0">
          <legend className="sr-only">Choose a rival</legend>
          <div className="-mx-4 overflow-x-auto border-b border-ink/10 px-4 [scrollbar-width:none] sm:-mx-6 sm:px-6 md:-mx-10 md:px-10 lg:mx-0 lg:px-0">
            <div
              className="relative grid min-w-[42rem] lg:min-w-0"
              style={{ gridTemplateColumns: `repeat(${count}, minmax(0, 1fr))` }}
            >
              {verdicts.map((verdict, index) => (
                <div key={verdict.name}>
                  <input
                    id={`hub-rival-${index}`}
                    type="radio"
                    name="hub-rival"
                    defaultChecked={index === 0}
                    className="peer sr-only"
                  />
                  <label
                    htmlFor={`hub-rival-${index}`}
                    className="flex cursor-pointer items-center justify-center gap-2.5 px-3 py-3.5 text-[14.5px] font-semibold whitespace-nowrap text-ink-tertiary transition-[color,transform] duration-150 ease-out select-none peer-checked:text-ink peer-focus-visible:outline-2 peer-focus-visible:-outline-offset-2 peer-focus-visible:outline-brand-400 active:scale-[0.98] [@media(hover:hover)]:hover:text-ink"
                  >
                    <RivalLogo name={verdict.name} size={20} />
                    {verdict.name}
                  </label>
                </div>
              ))}
              <span
                aria-hidden="true"
                className="hub-underline pointer-events-none absolute bottom-0 left-0 h-0.5 bg-brand-400"
                style={{ width: `${100 / count}%` }}
              />
            </div>
          </div>
        </fieldset>

        <div className="hub-stack mt-8">
          {verdicts.map((verdict, index) => (
            <div
              key={verdict.name}
              id={`hub-rival-panel-${index}`}
              className="hub-panel"
              role="group"
              aria-label={`Meeting Flow vs ${verdict.name}`}
            >
              <div className={cn(PANEL, "overflow-hidden lg:grid lg:grid-cols-2")}>
                <div data-stagger style={{ "--r": 0 } as React.CSSProperties} className="p-6 sm:p-8">
                  <h3 className="flex items-center gap-3 font-display text-[22px] leading-tight font-extrabold tracking-[-0.03em] text-ink">
                    <RivalLogo name={verdict.name} size={30} />
                    {verdict.name}
                  </h3>
                  <p className="mt-1.5 text-[13.5px] text-ink-tertiary">
                    {verdict.builtFor}, from {verdict.from}
                  </p>
                  <p className="mt-6 text-[14px] font-semibold text-ink-secondary">Pick {verdict.name} if</p>
                  <ul className="mt-3 space-y-3">
                    {verdict.them.map((line) => (
                      <li key={line} className="flex gap-3 text-[15px] leading-snug text-ink-secondary">
                        <span aria-hidden="true" className="mt-[9px] h-px w-3 shrink-0 bg-ink/40" />
                        {line}
                      </li>
                    ))}
                  </ul>
                </div>
                <div data-stagger style={{ "--r": 2 } as React.CSSProperties} className="border-t border-brand-400/25 bg-brand-400/[0.08] p-6 sm:p-8 lg:border-t-0 lg:border-l">
                  <h3 className="flex items-center gap-3 font-display text-[22px] leading-tight font-extrabold tracking-[-0.03em] text-ink">
                    <RivalLogo name="Meeting Flow" size={30} />
                    Meeting Flow
                  </h3>
                  <p className="mt-1.5 text-[13.5px] text-ink-tertiary">Free plan, overlay hidden on every plan</p>
                  <p className="mt-6 text-[14px] font-semibold text-brand-300">Pick Meeting Flow if</p>
                  <ul className="mt-3 space-y-3">
                    {verdict.us.map((line) => (
                      <li key={line} className="flex gap-3 text-[15px] leading-snug text-ink">
                        <Check className="mt-0.5 size-4 shrink-0 text-brand-300" strokeWidth={2.5} aria-hidden="true" />
                        {line}
                      </li>
                    ))}
                  </ul>
                  <Link
                    href={verdict.href}
                    aria-label={`Meeting Flow vs ${verdict.name}, full comparison`}
                    className="group/full mt-6 inline-flex min-h-11 items-center gap-1.5 text-[14px] font-semibold text-brand-300 transition-transform duration-150 ease-out active:scale-[0.97]"
                  >
                    Full comparison
                    <ArrowRight
                      className="size-4 transition-transform duration-150 ease-out group-hover/full:translate-x-0.5"
                      aria-hidden="true"
                    />
                  </Link>
                </div>
              </div>
            </div>
          ))}
        </div>
      </div>
    </SeamSection>
  );
}

/* -------------------------------------------------------------------------- */
/* How you pay                                                                 */
/* -------------------------------------------------------------------------- */

export type PayProduct = { name: string; href?: string; us?: boolean };
export type PayGroup = { title: string; blurb: string; products: PayProduct[] };

export function HowYouPay({ groups }: { groups: PayGroup[] }) {
  return (
    <SeamSection id="pricing-models" glow="left" className={cn(SECTION, BAND)}>
      <SectionHead title="AI interview assistant pricing models" />
      <div className="mt-9 grid gap-10 lg:mt-12 lg:grid-cols-3 lg:gap-14">
        {groups.map((group, index) => (
          <div key={group.title} className="hub-rise" style={{ "--i": index } as React.CSSProperties}>
            <h3 className="font-display text-[21px] leading-tight font-bold tracking-[-0.025em] text-ink">{group.title}</h3>
            <p className="mt-2 text-[15px] leading-snug text-ink-secondary">{group.blurb}</p>
            <ul className="mt-5 flex flex-wrap gap-2">
              {group.products.map((product) => (
                <li key={product.name}>
                  <Link
                    href={product.href ?? "/pricing"}
                    className="hub-chip inline-flex min-h-10 items-center gap-2 rounded-full border px-4 text-[14px] font-semibold text-ink transition-[border-color,transform] duration-150 ease-out active:scale-[0.97] [@media(hover:hover)]:hover:border-ink/30"
                  >
                    <RivalLogo name={product.name} size={18} />
                    {product.name}
                  </Link>
                </li>
              ))}
            </ul>
          </div>
        ))}
      </div>
    </SeamSection>
  );
}
