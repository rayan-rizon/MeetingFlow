import { emailColors as c, emailShell } from "./email-shell.generated.ts";
/** Escape every dynamic string before inserting it into compiled email HTML. */
export function escapeHtml(value: string): string {
  return value.replace(/[&<>"']/g, (char) => ({
    "&": "&amp;",
    "<": "&lt;",
    ">": "&gt;",
    '"': "&quot;",
    "'": "&#39;",
  }[char]!));
}
export type EmailDetail = { label: string; value: string };
export function renderEmailDocument(options: {
  title: string;
  preheader: string;
  heading: string;
  body: string;
  category?: string;
  icon?: "check" | "card" | "wallet" | "clock" | "shield" | "mail" | "key";
  details?: EmailDetail[];
  action?: { label: string; url: string };
  note?: string;
  code?: string;
}) {
  const e = escapeHtml;
  const details = options.details?.length
    ? `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="margin:28px 0 0;border-collapse:collapse;table-layout:fixed">${
      options.details.map((d, i) =>
        `<tr><td width="44%" valign="top" style="padding:12px 10px 12px 0;${
          i ? `border-top:1px solid ${c.rule};` : ""
        }font-size:14px;line-height:22px;color:${c.muted};overflow-wrap:anywhere;word-break:break-word">${
          e(d.label)
        }</td><td width="56%" valign="top" align="right" style="padding:12px 0;${
          i ? `border-top:1px solid ${c.rule};` : ""
        }font-size:14px;line-height:22px;color:${c.text};font-weight:500;overflow-wrap:anywhere;word-break:break-word">${
          e(d.value)
        }</td></tr>`
      ).join("")
    }</table>`
    : "";
  const code = options.code
    ? `<p style="margin:28px 0 0;padding:20px 12px;background-color:${c.inset};border-radius:6px;color:${c.text};font-family:Consolas,monospace;font-size:28px;line-height:38px;letter-spacing:4px;text-align:center">${
      e(options.code)
    }</p>`
    : "";
  const note = options.note
    ? `<p style="margin:${
      options.action ? "0" : "24px 0 0"
    };font-size:13px;line-height:21px;color:${c.muted}">${e(options.note)}</p>`
    : "";
  let html = emailShell;
  if (!options.action) {
    html = html.replace(/MF_ACTION_START[\s\S]*?MF_ACTION_END/, "");
  } else {html = html.replace("MF_ACTION_START", "").replace(
      "MF_ACTION_END",
      "",
    );}
  const slots: Record<string, string> = {
    PREHEADER: e(options.preheader),
    HEADING: e(options.heading),
    BODY: e(options.body),
    CATEGORY: e(options.category ?? "Account update"),
    ICON: `${options.icon ?? "shield"}-neutral-v2`,
    ACTIONURL: e(options.action?.url ?? ""),
    ACTIONLABEL: e(options.action?.label ?? ""),
    DETAILS: details,
    CODE: code,
    NOTE: note,
  };
  // A single pass prevents user content resembling a slot from being substituted again.
  html = html.replace(/MF_SLOT_([A-Z]+)/g, (_, name) => slots[name] ?? "");
  return html.replace(
    /<title>[\s\S]*?<\/title>/,
    () => `<title>${e(options.title)}</title>`,
  );
}
