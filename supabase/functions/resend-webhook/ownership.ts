// The Resend account is shared with another product, and its webhook posts
// every email in the account to this function. Events for mail we did not send
// were being stored forever (305 of 305 rows, 100% foreign). The payload names
// the sender, so keep only events for our own sending domain. A payload with no
// sender is kept: the worker's reconcile step matches by email id and cannot be
// allowed to lose an event over a missing field.
export function isOwnEmail(from: unknown): boolean {
  if (typeof from !== "string" || from.trim() === "") return true;
  return /@meetingflowapp\.com>?\s*$/i.test(from.trim());
}
