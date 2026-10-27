/**
 * Identity and contact details used by the Terms and Privacy pages.
 *
 * These sit in one module because a legal page that names a different entity
 * than its sibling is worse than one that names none. Both pages read from
 * here, so registering a company or changing a support address is a one-line
 * edit rather than a hunt through prose.
 *
 * ─────────────────────────────────────────────────────────────────────────────
 * REVIEW BEFORE LAUNCH
 *
 * `name`, `jurisdiction` and `governingLaw` are placeholders reflecting where
 * the product is operated from today. They are not legal advice, and they must
 * be confirmed — ideally by a lawyer in the jurisdiction you actually trade
 * from — before you take payment from the public. If you incorporate, or sell
 * into the EU/UK at scale, both of these pages need another pass.
 * ─────────────────────────────────────────────────────────────────────────────
 */
export const LEGAL_ENTITY = {
  /** Trading name shown throughout the legal pages. */
  name: "Meeting Flow",
  /** Where the service is operated from. */
  jurisdiction: "Bangladesh",
  /** Courts and law governing the agreement. */
  governingLaw: "the laws of Bangladesh",
  /** Venue for disputes that are not resolved informally. */
  venue: "the courts of Dhaka, Bangladesh",
  supportEmail: "support@meetingflowapp.com",
  privacyEmail: "privacy@meetingflowapp.com",
} as const;

/**
 * Shown as "last updated" on both legal pages.
 *
 * Kept as one constant so the two pages cannot claim different revision dates
 * after an edit that touched both.
 */
export const LEGAL_UPDATED = "27 October 2026";
