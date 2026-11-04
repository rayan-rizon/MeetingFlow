import { AnimatePresence, motion } from "framer-motion";
import { annualMonthlyCents, annualTotalCents, formatMoney } from "@/lib/plans";
import type { SelectablePlan, Billing } from "./plan-selector";
const SMOOTH_OUT_EASE = [0.22, 1, 0.36, 1] as const;
const REEL_DIGITS = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9] as const;

function RollingPrice({
  value,
  billing,
  free,
}: {
  value: string;
  billing: Billing;
  free?: boolean;
}) {
  if (free) {
    return (
      <span className="tabular inline-block text-3xl font-extrabold tracking-tight text-white sm:text-4xl">
        {value}
      </span>
    );
  }

  let digitOrder = 0;

  return (
    <span className="tabular inline-flex items-baseline text-3xl font-extrabold tracking-tight text-white sm:text-4xl">
      <span className="sr-only">{value}</span>
      <span aria-hidden="true" className="inline-flex items-center">
        {value.split("").map((char, index) => {
          const digit = Number.parseInt(char, 10);
          if (Number.isNaN(digit)) {
            return (
              <span key={`sep-${index}`} className="inline-block leading-[1.15]">
                {char}
              </span>
            );
          }

          const staggerIndex = digitOrder++;
          const targetIndex = billing === "annual" ? 10 + digit : digit;

          return (
            <span
              key={`digit-${staggerIndex}`}
              className="relative inline-flex h-[1.15em] overflow-hidden leading-[1.15] [mask-image:linear-gradient(to_bottom,transparent_0%,#000_14%,#000_86%,transparent_100%)] [-webkit-mask-image:linear-gradient(to_bottom,transparent_0%,#000_14%,#000_86%,transparent_100%)]"
            >
              <span className="invisible select-none">8</span>
              <span
                className="absolute inset-x-0 top-0 flex flex-col items-center will-change-transform transition-transform duration-[900ms] ease-[cubic-bezier(0.22,1,0.36,1)] motion-reduce:transition-none"
                style={{
                  transform: `translate3d(0, -${targetIndex * 5}%, 0)`,
                  transitionDelay: `${staggerIndex * 65}ms`,
                }}
              >
                {REEL_DIGITS.map((num, reelIdx) => (
                  <span
                    key={reelIdx}
                    className="flex h-[1.15em] items-center justify-center select-none"
                  >
                    {num}
                  </span>
                ))}
              </span>
            </span>
          );
        })}
      </span>
    </span>
  );
}

export function PlanPrice({ plan, billing, reduceMotion }: {
  plan: SelectablePlan;
  billing: Billing;
  reduceMotion: boolean | null;
}) {
  const { annualSavingsPercent, hasAnnualSavings, regularMonthlyPrice, formattedPrice, billingSubtext } = planPriceDetails(plan, billing);
  return (
    <div className="mt-4 border-t border-white/[0.06] pt-4">
      <div className="flex flex-wrap items-end justify-between gap-x-3 gap-y-1">
        <div className="flex items-baseline gap-1.5">
          <RollingPrice
            value={formattedPrice}
            billing={billing}
          />
          <span className="text-[13px] font-medium text-ink-tertiary">/ month</span>
        </div>
        {billing === "annual" && hasAnnualSavings ? (
          <span
            className="mb-0.5 rounded-md border border-white/[0.1] bg-white/[0.045] px-2 py-1 text-[11px] font-semibold text-ink-secondary"
            aria-label={`Regular monthly price ${regularMonthlyPrice}`}
          >
            <span className="mr-1 text-ink-tertiary">was</span>
            <span className="tabular line-through decoration-white/60 decoration-1">
              {regularMonthlyPrice}
            </span>
            <span className="ml-0.5 text-ink-tertiary">/ mo</span>
          </span>
        ) : null}
      </div>
      <div className="mt-1 min-h-[18px] overflow-hidden">
        <PriceSubtext billing={billing} reduceMotion={reduceMotion} billingSubtext={billingSubtext} />
      </div>
      {billing === "annual" && hasAnnualSavings ? (
        <p className="mt-1.5 inline-flex rounded-full bg-brand-400/[0.12] px-2 py-0.5 text-[10.5px] font-bold text-brand-300">
          Save {annualSavingsPercent}% with annual billing
        </p>
      ) : null}
    </div>
  );
}

function planPriceDetails(plan: SelectablePlan, billing: Billing) {
  const priceCents = plan.price_usd_cents;
  const shown =
    billing === "annual" ? annualMonthlyCents(priceCents, plan.price_usd_annual_cents) : priceCents;
  const annualTotal = annualTotalCents(priceCents, plan.price_usd_annual_cents);
  const annualSavingsPercent = priceCents > 0
    ? Math.round(((priceCents * 12 - annualTotal) / (priceCents * 12)) * 100)
    : 0;
  const hasAnnualSavings =
    annualTotal < priceCents * 12 && annualSavingsPercent > 0;
  const regularMonthlyPrice = formatMoney(priceCents);
  const formattedPrice = formatMoney(shown);
  const billingSubtext = billing === "annual"
    ? `${formatMoney(annualTotal)} billed yearly${annualSavingsPercent > 0 ? ` · Save ${annualSavingsPercent}%` : ""
    }`
    : "Billed monthly";

  return { annualSavingsPercent, hasAnnualSavings, regularMonthlyPrice, formattedPrice, billingSubtext };
}

function PriceSubtext({ billing, reduceMotion, billingSubtext }: {
  billing: Billing;
  reduceMotion: boolean | null;
  billingSubtext: string;
}) {
  const slideDir = billing === "annual" ? 1 : -1;
  return (
    <AnimatePresence mode="popLayout" initial={false}>
      <motion.p
        key={`${billing}-sub`}
        initial={
          reduceMotion
            ? false
            : {
              opacity: 0,
              y: slideDir * 4,
              filter: "blur(1.5px)",
            }
        }
        animate={{
          opacity: 1,
          y: 0,
          filter: "blur(0px)",
        }}
        exit={
          reduceMotion
            ? undefined
            : {
              opacity: 0,
              y: slideDir * -4,
              filter: "blur(1.5px)",
            }
        }
        transition={{
          duration: 0.38,
          ease: SMOOTH_OUT_EASE,
        }}
        className="text-xs text-ink-tertiary will-change-[transform,opacity,filter]"
      >
        {billingSubtext}
      </motion.p>
    </AnimatePresence>
  );
}
