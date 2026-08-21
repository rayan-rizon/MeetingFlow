"use client";

import { useActionState } from "react";
import { useFormStatus } from "react-dom";
import { Save } from "lucide-react";
import {
  Button,
  Chip,
  Deck,
  FIELD,
  Field,
  NUM,
  Notice,
  ReadOnlyNote,
} from "@/components/console/kit";
import type { EditableCreditPack } from "@/lib/admin";
import { cn } from "@/lib/utils";
import { updateCreditPack } from "../actions";
import { IDLE } from "../action-state";

/** Same rate the product quotes everywhere else. */
const CREDITS_PER_ASSISTED_MINUTE = 17;
/** Mid-market rate, August 2026. Only used to compare value across currencies. */
const BDT_PER_USD = 122.4;
/** A credit is a buffered $0.001 of provider cost; the real cost is that ÷ 1.2. */
const PROVIDER_USD_PER_CREDIT = 0.001 / 1.2;

function SaveButton({ disabled }: { disabled: boolean }) {
  const { pending } = useFormStatus();
  return (
    <Button type="submit" disabled={pending || disabled} loading={pending}>
      {pending ? null : <Save aria-hidden="true" className="size-3.5" />}
      Save
    </Button>
  );
}

/**
 * Top-up packs, editable in both currencies.
 *
 * Pack pricing previously lived only in migrations, so tuning it meant a
 * deploy — which in practice meant it never got tuned, and the entry pack
 * drifted to several times the per-credit rate of the subscription it tops up.
 *
 * The margin and value readouts are the point of this editor: a pack has to be
 * worse value than upgrading (or nobody upgrades) without being punitive, and
 * that is a judgement you can only make with both numbers in front of you.
 */
export function PackEditor({
  pack,
  readOnly,
  planCreditsPerUsd,
}: {
  pack: EditableCreditPack;
  readOnly: boolean;
  /** Best subscription rate, for the "is this a fair top-up" comparison. */
  planCreditsPerUsd: number | null;
}) {
  const [state, action] = useActionState(updateCreditPack, IDLE);

  const usd = pack.price_usd_cents / 100;
  const bdtUsd = pack.price_bdt_cents / 100 / BDT_PER_USD;
  const usdPerCredit = usd > 0 ? pack.credits / usd : 0;
  const bdtPerCredit = bdtUsd > 0 ? pack.credits_bdt / bdtUsd : 0;
  const usdMargin = usd > 0 ? 1 - (pack.credits * PROVIDER_USD_PER_CREDIT) / usd : 0;
  const bdtMargin = bdtUsd > 0 ? 1 - (pack.credits_bdt * PROVIDER_USD_PER_CREDIT) / bdtUsd : 0;

  // How much dearer per credit this pack is than the best subscription rate.
  const markup = planCreditsPerUsd && usdPerCredit > 0 ? planCreditsPerUsd / usdPerCredit : null;
  const markupTone = markup == null ? "idle" : markup > 2.5 ? "warn" : markup < 1 ? "warn" : "ok";

  return (
    <Deck>
      <form action={action}>
        <input type="hidden" name="id" value={pack.id} />

        <div className="flex flex-wrap items-center justify-between gap-3 border-b border-hairline-subtle px-4 py-3">
          <div className="flex items-center gap-2">
            <h3 className="font-display text-[15px] font-bold tracking-tight text-ink">
              {pack.name}
            </h3>
            <span className={cn(NUM, "text-[10px] text-ink-faint")}>{pack.id}</span>
          </div>
          <div className="flex flex-wrap items-center gap-2">
            {markup != null ? (
              <Chip tone={markupTone}>
                {markup < 1
                  ? `${(1 / markup).toFixed(1)}× cheaper than upgrading`
                  : `${markup.toFixed(1)}× the plan rate`}
              </Chip>
            ) : null}
            <Chip tone={pack.is_active ? "ok" : "idle"}>
              {pack.is_active ? "On sale" : "Hidden"}
            </Chip>
          </div>
        </div>

        <div className="grid gap-3 p-4 sm:grid-cols-2 lg:grid-cols-4">
          <Field label="Display name" htmlFor={`${pack.id}-name`}>
            <input
              id={`${pack.id}-name`}
              name="name"
              defaultValue={pack.name}
              disabled={readOnly}
              className={FIELD}
            />
          </Field>

          <Field
            label="Price USD"
            htmlFor={`${pack.id}-usd`}
            hint={`In cents · margin ${(usdMargin * 100).toFixed(0)}%`}
          >
            <input
              id={`${pack.id}-usd`}
              name="price_usd_cents"
              type="number"
              min={1}
              defaultValue={pack.price_usd_cents}
              disabled={readOnly}
              className={cn(FIELD, NUM)}
            />
          </Field>

          <Field
            label="Price BDT"
            htmlFor={`${pack.id}-bdt`}
            hint={`In cents · margin ${(bdtMargin * 100).toFixed(0)}%`}
          >
            <input
              id={`${pack.id}-bdt`}
              name="price_bdt_cents"
              type="number"
              min={1}
              defaultValue={pack.price_bdt_cents}
              disabled={readOnly}
              className={cn(FIELD, NUM)}
            />
          </Field>

          <Field label="Sort order" htmlFor={`${pack.id}-sort`} hint="Low to high">
            <input
              id={`${pack.id}-sort`}
              name="sort_order"
              type="number"
              defaultValue={pack.sort_order ?? 0}
              disabled={readOnly}
              className={cn(FIELD, NUM)}
            />
          </Field>

          <Field
            label="Credits granted (USD)"
            htmlFor={`${pack.id}-credits`}
            hint={`${usdPerCredit.toFixed(0)} cr/$ · ~${Math.floor(pack.credits / CREDITS_PER_ASSISTED_MINUTE)} min`}
          >
            <input
              id={`${pack.id}-credits`}
              name="credits"
              type="number"
              min={1}
              defaultValue={pack.credits}
              disabled={readOnly}
              className={cn(FIELD, NUM)}
            />
          </Field>

          <Field
            label="Credits granted (BDT)"
            htmlFor={`${pack.id}-credits-bdt`}
            hint={`${bdtPerCredit.toFixed(0)} cr/$ · ~${Math.floor(pack.credits_bdt / CREDITS_PER_ASSISTED_MINUTE)} min`}
          >
            <input
              id={`${pack.id}-credits-bdt`}
              name="credits_bdt"
              type="number"
              min={1}
              defaultValue={pack.credits_bdt}
              disabled={readOnly}
              className={cn(FIELD, NUM)}
            />
          </Field>

          <Field label="Availability" htmlFor={`${pack.id}-active`}>
            <label className="flex h-9 items-center gap-2.5 rounded-lg border border-hairline bg-white/[0.03] px-2.5">
              <input
                id={`${pack.id}-active`}
                name="is_active"
                type="checkbox"
                defaultChecked={pack.is_active ?? false}
                disabled={readOnly}
                className="size-3.5 accent-[var(--color-brand-400)]"
              />
              <span className="text-[12.5px] text-ink-secondary">Offer at checkout</span>
            </label>
          </Field>
        </div>

        <div className="flex flex-wrap items-center gap-3 border-t border-hairline-subtle px-4 py-3">
          {readOnly ? <ReadOnlyNote /> : <SaveButton disabled={readOnly} />}
          {state.status !== "idle" ? (
            <Notice status={state.status === "success" ? "success" : "error"}>
              {state.message}
            </Notice>
          ) : null}
        </div>
      </form>
    </Deck>
  );
}
