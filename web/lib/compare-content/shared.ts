import type { CompareCell } from "../compare-pages";

export const REPORT_CELL: CompareCell = {
  value: "Post-call report with a follow-up email",
  state: "yes",
  note: "Send the notes to Slack or Notion. Reports are kept on your device.",
};

export const NO_BOT: CompareCell = { value: "No bot joins the call", state: "yes" };
