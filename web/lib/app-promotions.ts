/**
 * Validation for the admin "Offers" form. It mirrors the database constraints
 * on `app_promotions` (and the app's own link check) so an admin gets a clear
 * message here instead of a constraint name, and so a bad row never reaches
 * the database. The database still enforces every rule on its own.
 *
 * No imports on purpose: the tests load this file directly.
 */

export type PromotionRow = {
  style: "strip" | "toast";
  title: string;
  body: string | null;
  cta_label: string | null;
  cta_url: string | null;
  starts_at: string;
  ends_at: string;
  platform: "all" | "mac" | "windows";
  audience: "all" | "free" | "paid";
  priority: number;
  dismissible: boolean;
  min_app_version: string | null;
  is_active: boolean;
};

export type PromotionParse =
  | { ok: true; value: PromotionRow }
  | { ok: false; field: string; message: string };

type Fields = Record<string, string | undefined>;

export const MAX_TITLE = 80;
export const MAX_BODY = 200;
export const MAX_CTA_LABEL = 24;
const MAX_DAYS = 120;
const DAY_MS = 24 * 60 * 60 * 1000;

/** Offer links open only our own site over https. Same rule as the database and the app. */
const OWN_SITE_URL = /^https:\/\/(www\.)?meetingflowapp\.com(\/[^\s@]*)?$/;
const LOCAL_DATETIME = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2})?$/;

const fail = (field: string, message: string): PromotionParse => ({ ok: false, field, message });
const text = (fields: Fields, key: string) => (fields[key] ?? "").trim();

/** A `datetime-local` value is read as UTC; the form says so next to the field. */
function parseUtc(value: string): Date | null {
  if (!LOCAL_DATETIME.test(value)) return null;
  const date = new Date(`${value}${value.length === 16 ? ":00" : ""}Z`);
  return Number.isNaN(date.getTime()) ? null : date;
}

export function parsePromotionForm(fields: Fields, now: Date = new Date()): PromotionParse {
  const style = text(fields, "style");
  if (style !== "strip" && style !== "toast") return fail("style", "Choose a top strip or a corner card.");

  const title = text(fields, "title");
  if (title.length < 1 || title.length > MAX_TITLE) return fail("title", `Title is required, up to ${MAX_TITLE} characters.`);

  const body = text(fields, "body");
  if (body.length > MAX_BODY) return fail("body", `Details can be up to ${MAX_BODY} characters.`);

  const ctaLabel = text(fields, "cta_label");
  const ctaUrl = text(fields, "cta_url");
  if (ctaUrl && !ctaLabel) return fail("cta_label", "Add button text for the link.");
  if (ctaLabel && !ctaUrl) return fail("cta_url", "Add the link for the button, or clear the button text.");
  if (ctaLabel.length > MAX_CTA_LABEL) return fail("cta_label", `Button text can be up to ${MAX_CTA_LABEL} characters.`);
  if (ctaUrl && (ctaUrl.length > 300 || !OWN_SITE_URL.test(ctaUrl))) {
    return fail("cta_url", "Links must start with https://meetingflowapp.com and contain no spaces.");
  }

  const startsRaw = text(fields, "starts_at");
  const starts = startsRaw ? parseUtc(startsRaw) : now;
  if (!starts) return fail("starts_at", "Enter a valid start time, or leave it empty to start now.");

  const ends = parseUtc(text(fields, "ends_at"));
  if (!ends) return fail("ends_at", "Enter when the offer ends (UTC).");
  if (ends.getTime() <= now.getTime()) return fail("ends_at", "The end time is already past.");
  if (ends.getTime() <= starts.getTime()) return fail("ends_at", "The offer must end after it starts.");
  if (ends.getTime() - starts.getTime() > MAX_DAYS * DAY_MS) return fail("ends_at", `An offer can run at most ${MAX_DAYS} days.`);

  const platform = text(fields, "platform") || "all";
  if (platform !== "all" && platform !== "mac" && platform !== "windows") return fail("platform", "Choose All, Mac or Windows.");

  const audience = text(fields, "audience") || "all";
  if (audience !== "all" && audience !== "free" && audience !== "paid") return fail("audience", "Choose Everyone, Free or Paid.");

  const priorityRaw = text(fields, "priority") || "0";
  const priority = /^-?\d+$/.test(priorityRaw) ? Number(priorityRaw) : NaN;
  if (!Number.isInteger(priority) || priority < -100 || priority > 100) return fail("priority", "Priority is a whole number from -100 to 100.");

  const minVersion = text(fields, "min_app_version");
  if (minVersion && !/^[0-9]+(\.[0-9]+){0,3}$/.test(minVersion)) return fail("min_app_version", "Use a version like 1.2.0, or leave it empty.");

  return {
    ok: true,
    value: {
      style,
      title,
      body: body || null,
      cta_label: ctaLabel || null,
      cta_url: ctaUrl || null,
      starts_at: starts.toISOString(),
      ends_at: ends.toISOString(),
      platform,
      audience,
      priority,
      dismissible: fields.dismissible === "on" || fields.dismissible === "true",
      min_app_version: minVersion || null,
      is_active: true,
    },
  };
}
