/**
 * Kept out of `actions.ts` deliberately: a `"use server"` file may only
 * export async functions — every other export (including a plain const
 * object) gets rewritten into a broken server-action reference. This is the
 * same class of bug `app/dashboard/setup/constants.ts` exists to avoid.
 */

export type ActionState = {
  status: "idle" | "success" | "error";
  message: string;
  fieldErrors?: Record<string, string>;
  reference?: string;
  code?: string;
  support?: boolean;
};

export const IDLE: ActionState = { status: "idle", message: "" };
