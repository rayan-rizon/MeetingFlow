import { MAX_OUTPUT_TOKENS } from "./credit-pricing.ts";

export const MAX_PROMPT_CHARACTERS = 120_000;
export const MAX_SYSTEM_INSTRUCTION_CHARACTERS = 60_000;
export const MAX_VISION_IMAGE_BYTES = 8 * 1024 * 1024;

const ALLOWED_VISION_IMAGE_MIME_TYPES = new Set([
  "image/jpeg",
  "image/png",
  "image/webp",
  "image/gif",
]);

/** What is wrong with a request body, and the HTTP status that says so. */
export interface PayloadProblem {
  error: string;
  status: number;
}

/**
 * The first thing wrong with a text-generation request, or `null`. Checked in
 * order (prompt, system instruction, output limit), so one problem is reported.
 */
export function validateGenerationPayload(body: any): PayloadProblem | null {
  return validatePrompt(body) ?? validateSystemInstruction(body) ?? validateMaxOutputTokens(body);
}

/**
 * A vision request: the generation fields, then an image that is present, not
 * too large and of an allowed type. Returns the type, lowercased and trimmed.
 */
export function validateVisionPayload(body: any): PayloadProblem | { mimeType: string } {
  const problem = validateGenerationPayload(body) ?? validateImage(body);
  return problem ?? validatedImageMimeType(body);
}

function validateImage(body: any): PayloadProblem | null {
  if (!isNonEmptyString(body.image_base64)) return { error: "Image payload is required", status: 400 };
  const tooLarge = estimateBase64DecodedBytes(body.image_base64) > MAX_VISION_IMAGE_BYTES;
  return tooLarge ? { error: "Image payload too large", status: 413 } : null;
}

const isNonBlankString = (value: unknown): value is string => typeof value === "string" && value.trim().length > 0;
const isNonEmptyString = (value: unknown): value is string => typeof value === "string" && value.length > 0;

export function estimateBase64DecodedBytes(value: string): number {
  const normalized = value.replace(/\s/g, "");
  if (normalized.length === 0) return 0;
  const padding = normalized.endsWith("==") ? 2 : normalized.endsWith("=") ? 1 : 0;
  return Math.floor((normalized.length * 3) / 4) - padding;
}

function validatePrompt(body: any): PayloadProblem | null {
  if (!isNonBlankString(body?.prompt)) return { error: "Prompt is required", status: 400 };
  return body.prompt.length > MAX_PROMPT_CHARACTERS ? { error: "Prompt payload too large", status: 413 } : null;
}

function validateSystemInstruction(body: any): PayloadProblem | null {
  const systemInstruction = body?.system_instruction ?? body?.systemInstruction;
  if (systemInstruction == null) return null;
  if (typeof systemInstruction !== "string") return { error: "System instruction must be text", status: 400 };
  return systemInstruction.length > MAX_SYSTEM_INSTRUCTION_CHARACTERS
    ? { error: "System instruction payload too large", status: 413 }
    : null;
}

function validateMaxOutputTokens(body: any): PayloadProblem | null {
  const maxOutputTokens = body?.maxOutputTokens ?? body?.max_output_tokens;
  if (maxOutputTokens == null || isOutputLimit(maxOutputTokens)) return null;
  return { error: `maxOutputTokens must be an integer between 1 and ${MAX_OUTPUT_TOKENS}`, status: 400 };
}

const isOutputLimit = (value: unknown): boolean =>
  Number.isInteger(value) && (value as number) >= 1 && (value as number) <= MAX_OUTPUT_TOKENS;

function validatedImageMimeType(body: any): PayloadProblem | { mimeType: string } {
  if (typeof body?.image_mime_type !== "string") {
    return { error: "Image MIME type is required", status: 400 };
  }
  const mimeType = body.image_mime_type.trim().toLowerCase();
  if (!ALLOWED_VISION_IMAGE_MIME_TYPES.has(mimeType)) {
    return { error: "Unsupported image MIME type", status: 400 };
  }
  return { mimeType };
}
