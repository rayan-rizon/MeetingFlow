/**
 * Kept out of `actions.ts` deliberately: a `"use server"` file may only
 * export async functions — every other export (including a plain const
 * array) gets rewritten into a broken server-action reference, which is what
 * caused `EXPERIENCE_LEVELS.map is not a function` on the client.
 */

/** Mirrors the `meeting_type` check constraint on `user_setup_profiles`. */
export const MEETING_TYPES = [
  "Interview",
  "Business Meeting",
  "Client / Support Call",
  "Presentation / Workshop",
  "Casual Conversation",
  "Brainstorming / Ideation",
  "General",
] as const;

export const EXPERIENCE_LEVELS = [
  "Student / Intern",
  "Junior",
  "Mid-Level",
  "Senior",
  "Lead / Principal",
  "Executive",
] as const;

export const LANGUAGES = [
  { code: "en", label: "English" },
  { code: "es", label: "Spanish" },
  { code: "fr", label: "French" },
  { code: "de", label: "German" },
  { code: "pt", label: "Portuguese" },
  { code: "hi", label: "Hindi" },
  { code: "bn", label: "Bengali" },
  { code: "ar", label: "Arabic" },
  { code: "zh", label: "Chinese" },
  { code: "ja", label: "Japanese" },
] as const;
