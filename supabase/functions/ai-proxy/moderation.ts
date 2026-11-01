import type { ModerationVerdict } from "./instruction-screen.ts";

const MAX_MODERATION_CHUNK_CHARACTERS = 12_000;
const MODERATION_CHUNK_OVERLAP = 256;

/**
 * The text cut into pieces the moderation endpoint accepts. Each piece starts
 * a little before the previous one ended, so a phrase that falls on a seam is
 * still seen whole.
 */
export function moderationChunks(text: string): string[] {
  const chunks: string[] = [];
  const step = MAX_MODERATION_CHUNK_CHARACTERS - MODERATION_CHUNK_OVERLAP;
  for (let start = 0; start < text.length; start += step) {
    chunks.push(text.slice(start, start + MAX_MODERATION_CHUNK_CHARACTERS));
  }
  return chunks;
}

/**
 * What the moderation endpoint said. Only a literal `flagged: true` blocks, and
 * an answer that is not a list of results is `unavailable`, never `clear`: the
 * caller decides what to do when the screen could not be read.
 */
export function moderationVerdictFromBody(data: any): ModerationVerdict {
  if (!Array.isArray(data?.results)) return "unavailable";
  return data.results.some((result: any) => result?.flagged === true) ? "flagged" : "clear";
}
