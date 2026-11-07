import Link from "next/link";
import { ArrowRight, ArrowUpRight, Check, Minus, X } from "lucide-react";
import { downloadButtonClassName } from "@/components/site/download-button-styles";
import type {
  CellState,
  CompareCell,
  CompareFacts,
  CompareGroup,
  CompareSource,
  PlanLine,
} from "@/lib/compare-pages";
import { tally } from "@/lib/compare-pages";
import { cn } from "@/lib/utils";

/**
 * Building blocks for the comparison pages. Server components only, so every
 * figure is in the initial HTML for search and for readers without scripts.
 *
 * Colour carries one meaning here: brand orange marks where Meeting Flow is
 * ahead, a pale rule marks where the other product is, and everything else
 * stays neutral. Ticks and crosses are neutral on purpose, so a row reads as
 * "what each one does" first and "who wins" second.
 */

const STATE_LABEL: Record<CellState, string> = {
  yes: "Yes",
  partial: "Partly",
  no: "No",
};

export function StatusMark({ state }: { state?: CellState }) {
  if (!state) return null;
  const Icon = state === "yes" ? Check : state === "no" ? X : Minus;
  return (
    <>
      <Icon
        className={cn(
          "mt-[3px] size-4 shrink-0",
          state === "yes" && "text-ink-secondary",
          state === "partial" && "text-ink-tertiary",
          state === "no" && "text-ink-faint",
        )}
        strokeWidth={2.5}
        aria-hidden="true"
      />
      <span className="sr-only">{STATE_LABEL[state]}: </span>
    </>
  );
}

function CellBody({ cell, strong }: { cell: CompareCell; strong?: boolean }) {
  return (
    <div className="flex gap-2.5">
      <StatusMark state={cell.state} />
      <div className="min-w-0">
        <p className={cn("text-[14px] leading-snug", strong ? "font-medium text-white [html[data-theme=light]_&]:text-[#171717]" : "text-ink-secondary")}>
          {cell.value}
        </p>
        {cell.note ? (
          <p className="mt-1 max-w-[46ch] text-[12.5px] leading-snug text-ink-tertiary">{cell.note}</p>
        ) : null}
      </div>
    </div>
  );
}

/** Left rule on the winning cell: orange for Meeting Flow, a pale rule for the other product. */
const EDGE_RULE: Record<"us" | "them", string> = {
  us: "shadow-[inset_2px_0_0_0_#ff5500] bg-brand-400/[0.07] [html[data-theme=light]_&]:bg-brand-400/[0.08]",
  them: "shadow-[inset_2px_0_0_0_rgba(255,255,255,0.55)] bg-white/[0.035] [html[data-theme=light]_&]:shadow-[inset_2px_0_0_0_rgba(0,0,0,0.25)] [html[data-theme=light]_&]:bg-black/[0.03]",
};

export function CompareTable({ groups, name }: { groups: CompareGroup[]; name: string }) {
  return (
    <div className="overflow-hidden rounded-[22px] border border-white/[0.08] bg-[#07070a] shadow-card [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:shadow-panel">
      {/* Stacked rows on phones, a real table from `sm` up. */}
      <table className="block w-full border-collapse text-left sm:table">
        <caption className="sr-only">
          Feature, price and platform comparison between Meeting Flow and {name}
        </caption>
        <thead className="hidden sm:table-header-group">
          <tr className="border-b border-white/[0.08] text-[13px] font-semibold [html[data-theme=light]_&]:border-black/[0.06]">
            <th scope="col" className="w-[24%] px-6 py-4 text-ink-tertiary">
              What we checked
            </th>
            <th scope="col" className="w-[38%] px-6 py-4 text-white [html[data-theme=light]_&]:text-[#171717]">
              <span className="inline-flex items-center gap-2">
                <span aria-hidden="true" className="size-1.5 rounded-full bg-brand-400 shadow-[0_0_8px_#ff5500]" />
                Meeting Flow
              </span>
            </th>
            <th scope="col" className="w-[38%] px-6 py-4 text-ink-secondary">
              {name}
            </th>
          </tr>
        </thead>
        {groups.map((group) => (
          <tbody key={group.title} className="block border-b border-white/[0.06] last:border-b-0 sm:table-row-group [html[data-theme=light]_&]:border-black/[0.06]">
            <tr className="block sm:table-row">
              <th
                scope="colgroup"
                colSpan={3}
                className="block bg-white/[0.025] px-5 py-3 text-left font-display text-[13.5px] font-bold tracking-[-0.01em] text-white sm:table-cell sm:px-6 [html[data-theme=light]_&]:bg-black/[0.02] [html[data-theme=light]_&]:text-[#171717]"
              >
                {group.title}
              </th>
            </tr>
            {group.rows.map((row) => (
              <tr key={row.feature} className="block border-t border-white/[0.05] sm:table-row [html[data-theme=light]_&]:border-black/[0.05]">
                <th
                  scope="row"
                  className="block px-5 pt-4 pb-2 align-top text-[14px] font-semibold text-white sm:table-cell sm:px-6 sm:py-4 sm:text-ink-secondary [html[data-theme=light]_&]:text-[#171717]"
                >
                  {row.feature}
                </th>
                <td
                  className={cn(
                    "block px-5 py-2 align-top before:mb-1 before:block before:text-[12px] before:font-semibold before:text-brand-300 before:content-['Meeting_Flow'] sm:table-cell sm:px-6 sm:py-4 sm:before:hidden",
                    row.edge === "us" && EDGE_RULE.us,
                  )}
                >
                  <CellBody cell={row.us} strong />
                  {row.edge === "us" ? <span className="sr-only">Meeting Flow is ahead on this row.</span> : null}
                </td>
                <td
                  data-label={name}
                  className={cn(
                    "block px-5 pt-2 pb-4 align-top before:mb-1 before:block before:text-[12px] before:font-semibold before:text-ink-tertiary before:content-[attr(data-label)] sm:table-cell sm:px-6 sm:py-4 sm:before:hidden",
                    row.edge === "them" && EDGE_RULE.them,
                  )}
                >
                  <CellBody cell={row.them} />
                  {row.edge === "them" ? <span className="sr-only">{name} is ahead on this row.</span> : null}
                </td>
              </tr>
            ))}
          </tbody>
        ))}
      </table>
    </div>
  );
}

/** One segmented bar: how many rows each side leads on, with the level rows in grey. */
export function EdgeTally({ groups, name }: { groups: CompareGroup[]; name: string }) {
  const { us, them, level, total } = tally(groups);
  const pct = (n: number) => `${(n / total) * 100}%`;
  return (
    <div>
      <div
        role="img"
        aria-label={`Meeting Flow leads on ${us} of ${total} rows, ${name} on ${them}, level on ${level}.`}
        className="flex h-2 gap-[3px] overflow-hidden rounded-full"
      >
        {us > 0 ? <span style={{ width: pct(us) }} className="rounded-full bg-brand-400" /> : null}
        {them > 0 ? <span style={{ width: pct(them) }} className="rounded-full bg-white/70 [html[data-theme=light]_&]:bg-black/40" /> : null}
        {level > 0 ? <span style={{ width: pct(level) }} className="rounded-full bg-white/[0.12] [html[data-theme=light]_&]:bg-black/[0.08]" /> : null}
      </div>
      <dl className="mt-4 flex flex-wrap gap-x-7 gap-y-2 text-[13.5px]">
        <TallyItem swatch="bg-brand-400" label="Meeting Flow ahead" value={us} />
        <TallyItem swatch="bg-white/70 [html[data-theme=light]_&]:bg-black/40" label={`${name} ahead`} value={them} />
        <TallyItem swatch="bg-white/[0.18] [html[data-theme=light]_&]:bg-black/[0.12]" label="Level" value={level} />
      </dl>
    </div>
  );
}

function TallyItem({ swatch, label, value }: { swatch: string; label: string; value: number }) {
  return (
    <div className="flex items-center gap-2">
      <span aria-hidden="true" className={cn("size-2 rounded-full", swatch)} />
      <dt className="text-ink-secondary">{label}</dt>
      <dd className="font-display font-bold text-white tabular-nums [html[data-theme=light]_&]:text-[#171717]">{value}</dd>
    </div>
  );
}

const GLANCE: { key: keyof CompareFacts; label: string }[] = [
  { key: "from", label: "Starts at" },
  { key: "free", label: "Free plan" },
  { key: "stealth", label: "Hidden from screen share" },
  { key: "platforms", label: "Runs on" },
];

/** The hero's right-hand panel: four facts, Meeting Flow on the left, the rival on the right. */
export function HeroGlance({ us, them, name }: { us: CompareFacts; them: CompareFacts; name: string }) {
  return (
    <div className="overflow-hidden rounded-[24px] border border-white/[0.1] bg-gradient-to-b from-[#0d0d12] to-[#060608] shadow-[0_30px_80px_-30px_rgba(255,85,0,0.25),inset_0_1px_0_rgba(255,255,255,0.05)] [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:shadow-panel">
      <dl>
        <div className="grid grid-cols-2 border-b border-white/[0.08] bg-white/[0.02] text-[13px] font-semibold [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-black/[0.02]">
          <dt className="flex items-center gap-2 px-5 py-3.5 text-white [html[data-theme=light]_&]:text-[#171717]">
            <span aria-hidden="true" className="size-1.5 rounded-full bg-brand-400 shadow-[0_0_8px_#ff5500]" />
            Meeting Flow
          </dt>
          <dt className="border-l border-white/[0.08] px-5 py-3.5 text-ink-secondary [html[data-theme=light]_&]:border-black/[0.06]">{name}</dt>
        </div>
        {GLANCE.map((item) => (
          <div key={item.key} className="border-b border-white/[0.06] last:border-b-0 [html[data-theme=light]_&]:border-black/[0.06]">
            <dd className="px-5 pt-3.5 text-[12.5px] font-semibold text-ink-tertiary">{item.label}</dd>
            <dd className="grid grid-cols-2 pt-1.5 pb-4">
              <span className="px-5 font-display text-[16px] leading-snug font-bold tracking-[-0.015em] text-white text-balance [html[data-theme=light]_&]:text-[#171717]">
                {String(us[item.key])}
              </span>
              <span className="border-l border-white/[0.08] px-5 text-[14.5px] leading-snug text-ink-secondary text-balance [html[data-theme=light]_&]:border-black/[0.06]">
                {String(them[item.key])}
              </span>
            </dd>
          </div>
        ))}
      </dl>
    </div>
  );
}

/** Hub hero panel: each product's cheapest paid plan per month, on one scale. */
export function HubPriceChart({ rows }: { rows: { name: string; facts: CompareFacts; us?: boolean }[] }) {
  const priced = rows
    .filter((row) => row.facts.fromMonthly != null)
    .sort((a, b) => (a.facts.fromMonthly ?? 0) - (b.facts.fromMonthly ?? 0));
  const unpriced = rows.filter((row) => row.facts.fromMonthly == null);
  const max = Math.max(1, ...priced.map((row) => row.facts.fromMonthly ?? 0));
  return (
    <div className="mx-auto w-full max-w-md rounded-[22px] border border-white/[0.1] bg-gradient-to-b from-[#0d0d12] to-[#060608] p-4 shadow-[inset_0_1px_0_rgba(255,255,255,0.05)] lg:mr-0 lg:ml-auto [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:shadow-panel">
      <div className="px-2 pt-1 pb-3">
        <h2 className="font-display text-[15px] font-bold tracking-[-0.01em] text-white [html[data-theme=light]_&]:text-[#171717]">Cheapest paid plan</h2>
        <p className="text-[12.5px] text-ink-tertiary">US dollars per month, as listed</p>
      </div>
      <ul className="space-y-1">
        {priced.map((row) => (
          <li
            key={row.name}
            className={cn(
              "rounded-xl px-3 py-2.5",
              row.us && "border border-brand-400/25 bg-brand-400/[0.08] [html[data-theme=light]_&]:border-brand-400/35 [html[data-theme=light]_&]:bg-brand-50",
            )}
          >
            <div className="flex items-baseline justify-between gap-4">
              <span className={cn("text-[13.5px] font-semibold", row.us ? "text-white [html[data-theme=light]_&]:text-[#171717]" : "text-ink-secondary")}>
                {row.name}
              </span>
              <span className="font-display text-[14px] font-bold text-white tabular-nums [html[data-theme=light]_&]:text-[#171717]">
                ${row.facts.fromMonthly?.toFixed(2)}
              </span>
            </div>
            <div className="mt-2 h-1.5 overflow-hidden rounded-full bg-white/[0.06] [html[data-theme=light]_&]:bg-black/[0.06]">
              <div
                style={{ width: `${Math.max(3, ((row.facts.fromMonthly ?? 0) / max) * 100)}%` }}
                className={cn(
                  "h-full rounded-full",
                  row.us ? "bg-gradient-to-r from-brand-500 to-brand-300" : "bg-white/35 [html[data-theme=light]_&]:bg-black/30",
                )}
              />
            </div>
          </li>
        ))}
        {unpriced.map((row) => (
          <li key={row.name} className="flex items-baseline justify-between gap-4 px-3 py-2.5 text-[13.5px]">
            <span className="font-semibold text-ink-secondary">{row.name}</span>
            <span className="text-ink-tertiary">Price not published</span>
          </li>
        ))}
      </ul>
      <p className="px-2 pt-3 pb-1 text-[12px] leading-snug text-ink-tertiary">
        Yearly rate where that is the lowest price.
      </p>
    </div>
  );
}

function PlanRow({ plan, max, tone }: { plan: PlanLine; max: number; tone: "us" | "them" }) {
  const width = plan.monthly == null || plan.monthly === 0 ? 0 : Math.max(2.5, (plan.monthly / max) * 100);
  const hidden = plan.stealth === "yes" ? "Overlay hidden" : plan.stealth === "no" ? "Not hidden from screen share" : "Overlay hiding by plan not stated";
  return (
    <li className="py-4 first:pt-0 last:pb-0">
      <div className="flex items-baseline justify-between gap-4">
        <h4 className="font-display text-[15px] font-bold tracking-[-0.01em] text-white [html[data-theme=light]_&]:text-[#171717]">{plan.name}</h4>
        <p className="shrink-0 text-right font-display text-[15px] font-bold text-white tabular-nums [html[data-theme=light]_&]:text-[#171717]">
          {plan.price}
          {plan.reported ? <span className="ml-1.5 text-[12px] font-medium text-ink-tertiary">reported</span> : null}
        </p>
      </div>
      <div className="mt-2.5 h-1.5 overflow-hidden rounded-full bg-white/[0.05] [html[data-theme=light]_&]:bg-black/[0.06]">
        {width > 0 ? (
          <div
            style={{ width: `${width}%` }}
            className={cn(
              "cmp-bar h-full rounded-full",
              tone === "us" ? "bg-gradient-to-r from-brand-500 to-brand-300" : "bg-white/45 [html[data-theme=light]_&]:bg-black/30",
              plan.reported && "opacity-60",
            )}
          />
        ) : null}
      </div>
      <p className="mt-2 text-[13px] leading-snug text-ink-secondary">{plan.detail}</p>
      <p
        className={cn(
          "mt-1 flex items-center gap-1.5 text-[12.5px] leading-snug",
          plan.stealth === "yes" ? "text-ink-secondary" : "text-ink-tertiary",
        )}
      >
        <StatusMark state={plan.stealth} />
        {hidden}
      </p>
    </li>
  );
}

/** Two ladders on one scale, so a $149.99 tier looks as far from $9.99 as it is. */
export function PriceLadders({ us, them, name }: { us: PlanLine[]; them: PlanLine[]; name: string }) {
  const max = Math.max(1, ...[...us, ...them].map((plan) => plan.monthly ?? 0));
  return (
    <div className="grid gap-4 lg:grid-cols-2">
      <LadderPanel title="Meeting Flow" tone="us" plans={us} max={max} />
      <LadderPanel title={name} tone="them" plans={them} max={max} />
    </div>
  );
}

function LadderPanel({
  title,
  tone,
  plans,
  max,
}: {
  title: string;
  tone: "us" | "them";
  plans: PlanLine[];
  max: number;
}) {
  return (
    <section
      aria-label={`${title} plans`}
      className={cn(
        "rounded-[22px] border bg-[#07070a] px-5 py-6 shadow-card sm:px-7 [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:shadow-panel",
        tone === "us" ? "border-brand-400/25 [html[data-theme=light]_&]:border-brand-400/35" : "border-white/[0.08] [html[data-theme=light]_&]:border-black/[0.08]",
      )}
    >
      <h3 className="mb-5 flex items-center gap-2 font-display text-[17px] font-bold tracking-[-0.015em] text-white [html[data-theme=light]_&]:text-[#171717]">
        {tone === "us" ? (
          <span aria-hidden="true" className="size-1.5 rounded-full bg-brand-400 shadow-[0_0_8px_#ff5500]" />
        ) : null}
        {title}
      </h3>
      <ul className="divide-y divide-white/[0.06] [html[data-theme=light]_&]:divide-black/[0.06]">
        {plans.map((plan) => (
          <PlanRow key={plan.name} plan={plan} max={max} tone={tone} />
        ))}
      </ul>
    </section>
  );
}

export function SourceList({ sources }: { sources: CompareSource[] }) {
  return (
    <ul className="divide-y divide-white/[0.06] overflow-hidden rounded-2xl border border-white/[0.08] bg-[#07070a] [html[data-theme=light]_&]:divide-black/[0.06] [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:shadow-panel">
      {sources.map((source) => (
        <li key={source.url}>
          <a
            href={source.url}
            target="_blank"
            rel="noopener noreferrer nofollow"
            className="group flex min-h-14 items-center justify-between gap-4 px-5 py-3.5 transition-colors duration-150 hover:bg-white/[0.03] focus-visible:bg-white/[0.03] [html[data-theme=light]_&]:hover:bg-black/[0.02] [html[data-theme=light]_&]:focus-visible:bg-black/[0.02]"
          >
            <span className="min-w-0">
              <span className="block text-[14.5px] font-semibold text-white [html[data-theme=light]_&]:text-[#171717]">{source.label}</span>
              {source.note ? <span className="block text-[13px] text-ink-tertiary">{source.note}</span> : null}
            </span>
            <ArrowUpRight
              className="size-4 shrink-0 text-ink-tertiary transition-[color,transform] duration-150 ease-out group-hover:-translate-y-px group-hover:translate-x-px group-hover:text-brand-300"
              aria-hidden="true"
            />
          </a>
        </li>
      ))}
    </ul>
  );
}

/** A compact link card to another comparison, with its one-line difference and entry price. */
export function ComparisonLink({
  href,
  name,
  blurb,
  from,
}: {
  href: string;
  name: string;
  blurb: string;
  from: string;
}) {
  return (
    <Link
      href={href}
      className="group flex h-full flex-col justify-between gap-5 rounded-2xl border border-white/[0.08] bg-gradient-to-b from-[#0b0b0f] to-[#060608] px-5 py-5 transition-[border-color,transform] duration-200 ease-out active:scale-[0.985] [@media(hover:hover)]:hover:border-white/[0.18] [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:shadow-panel [html[data-theme=light]_&]:[@media(hover:hover)]:hover:border-black/[0.14]"
    >
      <span>
        <span className="flex items-center justify-between gap-3 font-display text-[16px] font-bold tracking-[-0.015em] text-white [html[data-theme=light]_&]:text-[#171717]">
          Meeting Flow vs {name}
          <ArrowUpRight
            className="size-4 shrink-0 text-brand-300 transition-transform duration-150 ease-out group-hover:-translate-y-px group-hover:translate-x-px"
            aria-hidden="true"
          />
        </span>
        <span className="mt-1.5 block text-[14px] leading-snug text-ink-secondary">{blurb}</span>
      </span>
      <span className="text-[13px] text-ink-tertiary">
        {name} starts at <span className="font-semibold text-ink-secondary">{from}</span>
      </span>
    </Link>
  );
}

/** The left-aligned hero shell both comparison pages share. */
export function HeroShell({ children }: { children: React.ReactNode }) {
  return (
    <section className="relative isolate overflow-hidden bg-grain pt-28 pb-12 sm:pt-32 sm:pb-16 [html[data-theme=light]_&]:bg-[#FFF7ED]">
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="absolute -top-56 -left-24 h-[520px] w-[820px] rounded-full bg-[radial-gradient(ellipse_at_center,rgb(var(--brand-rgb)/0.13),transparent_66%)]" />
        <div className="absolute inset-0 bg-lattice-brand opacity-30 [mask-image:linear-gradient(to_bottom,black,transparent_85%)]" />
        <div className="absolute inset-x-0 bottom-0 h-40 bg-gradient-to-t from-[#030305] to-transparent [html[data-theme=light]_&]:from-[#FFF7ED]" />
      </div>
      <div className="mx-auto max-w-content px-4 sm:px-6 md:px-10">{children}</div>
    </section>
  );
}

/** Primary and secondary hero buttons, shared so both pages stay identical. */
export function HeroActions() {
  return (
    <div className="mt-7 flex flex-wrap items-center gap-3">
      <Link
        href="/download"
        className={`${downloadButtonClassName} min-h-11 gap-2 px-6 py-2.5 text-[14px] sm:min-h-12 sm:text-[15px]`}
      >
        <span className="relative">Try Meeting Flow free</span>
        <ArrowRight className="relative size-4 shrink-0" aria-hidden="true" />
      </Link>
      <Link
        href="/pricing"
        className="inline-flex min-h-11 items-center justify-center rounded-full border border-white/10 bg-gradient-to-b from-white/[0.08] to-white/[0.02] px-6 text-[14px] font-semibold text-white shadow-btn-3d-dark transition-[transform,border-color] duration-150 ease-out active:scale-[0.97] [@media(hover:hover)]:hover:-translate-y-0.5 [@media(hover:hover)]:hover:border-white/15 sm:min-h-12 sm:text-[15px] [html[data-theme=light]_&]:border-black/[0.1] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:text-[#171717] [html[data-theme=light]_&]:shadow-sm"
      >
        See pricing
      </Link>
    </div>
  );
}
