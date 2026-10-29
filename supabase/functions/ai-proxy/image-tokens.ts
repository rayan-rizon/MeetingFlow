// Input tokens a vision provider adds for one image, sized from the image's own
// pixels so the reservation follows what the apps actually upload.
//
// Measured on the live route 2026-10-29 (same code screen, prompt ~120 tokens):
//   1280×800  → Claude Haiku 5.5 1,481 in, GPT-6 Luna 1,338 in
//   2048×1280 → Claude Haiku 5.5 3,551 in, GPT-6 Luna 3,315 in
// width × height / 750 (Anthropic's published formula) is at or above both.

/** The fixed allowance used before images were sized: a 1280px screenshot. */
export const DEFAULT_IMAGE_TOKENS = 1_600;
const PIXELS_PER_TOKEN = 750;

/** Bytes decoded to find the size; JPEG SOF follows the ICC/EXIF segments. */
const HEADER_BYTES = 96 * 1024;

export function estimateImageTokens(imageBase64: unknown): number {
  if (typeof imageBase64 !== "string") return DEFAULT_IMAGE_TOKENS;
  const size = imagePixelSize(imageBase64);
  if (!size) return DEFAULT_IMAGE_TOKENS;
  return Math.max(DEFAULT_IMAGE_TOKENS, Math.ceil((size.width * size.height) / PIXELS_PER_TOKEN));
}

/** Pixel size of a base64 JPEG or PNG, read from its header; null otherwise. */
export function imagePixelSize(imageBase64: string): { width: number; height: number } | null {
  let bytes: Uint8Array;
  try {
    const head = imageBase64.replace(/\s/g, "").slice(0, Math.ceil(HEADER_BYTES / 3) * 4);
    const binary = atob(head);
    bytes = Uint8Array.from(binary, (char) => char.charCodeAt(0));
  } catch {
    return null;
  }
  return pngSize(bytes) ?? jpegSize(bytes);
}

function pngSize(bytes: Uint8Array): { width: number; height: number } | null {
  const signature = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
  if (bytes.length < 24 || !signature.every((byte, index) => bytes[index] === byte)) return null;
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  return positive(view.getUint32(16), view.getUint32(20));
}

function jpegSize(bytes: Uint8Array): { width: number; height: number } | null {
  if (bytes.length < 4 || bytes[0] !== 0xff || bytes[1] !== 0xd8) return null;
  let offset = 2;
  while (offset + 9 < bytes.length) {
    if (bytes[offset] !== 0xff) return null;
    const marker = bytes[offset + 1];
    if (marker === 0xff) { offset += 1; continue; }
    const length = (bytes[offset + 2] << 8) | bytes[offset + 3];
    // SOF0–SOF15 carry the frame size; C4 (DHT), C8 (JPG) and CC (DAC) do not.
    if (marker >= 0xc0 && marker <= 0xcf && marker !== 0xc4 && marker !== 0xc8 && marker !== 0xcc) {
      const height = (bytes[offset + 5] << 8) | bytes[offset + 6];
      const width = (bytes[offset + 7] << 8) | bytes[offset + 8];
      return positive(width, height);
    }
    if (length < 2) return null;
    offset += 2 + length;
  }
  return null;
}

function positive(width: number, height: number): { width: number; height: number } | null {
  return width > 0 && height > 0 ? { width, height } : null;
}
