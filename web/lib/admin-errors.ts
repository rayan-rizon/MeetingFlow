import type { ActionState } from "@/app/admin/action-state";

export function adminActionFailure(operation: string, error: { code?: string; message: string }): ActionState {
  const reference = `MF-${crypto.randomUUID()}`;
  const code = error.code && /^[A-Z0-9_]{1,40}$/.test(error.code) ? error.code : undefined;
  console.error(`[admin action] ${operation} failed`, { reference, code: error.code, message: error.message });
  return {
    status: "error", reference, code,
    // Validation, missing records, and transaction conflicts have a self-service recovery.
    // Permission/configuration/internal failures need an administrator with the logged reference.
    support: !["23505", "23503", "23502", "23514", "40001", "40P01", "PGRST116", "PGRST301", "RECORD_NOT_FOUND"].includes(code ?? ""),
    message: code === "RECORD_NOT_FOUND"
      ? "This record is no longer available, or your role cannot access it. Refresh the list before trying again."
      : code === "42501"
      ? "You don’t have permission to make this change. Ask an administrator to check your access."
      : `We couldn’t ${operation}. Refresh the record to check whether the change completed before trying again.`,
  };
}

export function fieldFailure(field: string, message: string): ActionState {
  return { status: "error", message: "Check the highlighted field and try again.", fieldErrors: { [field]: message } };
}
