// Characters per token, by script family. Values are conservative — they round
// toward over-reserving, which settles down cleanly.
const CHARS_PER_TOKEN_LATIN = 4.0;
const CHARS_PER_TOKEN_DENSE = 1.6;

export function estimateTokensForText(text: string): number {
  if (text.length === 0) return 0;

  // Sample rather than scan: a 120k-character prompt does not need a full pass
  // to establish which script it is written in.
  const stride = Math.max(1, Math.floor(text.length / 2_000));
  let sampled = 0;
  let dense = 0;
  for (let index = 0; index < text.length; index += stride) {
    const code = text.codePointAt(index) ?? 0;
    sampled += 1;
    if (isDenseScript(code)) dense += 1;
  }

  const denseRatio = sampled > 0 ? dense / sampled : 0;
  const charsPerToken =
    CHARS_PER_TOKEN_LATIN * (1 - denseRatio) + CHARS_PER_TOKEN_DENSE * denseRatio;
  return Math.ceil(text.length / charsPerToken);
}

const DENSE_SCRIPT_RANGES: ReadonlyArray<readonly [number, number]> = [
  [0x0590, 0x08ff], // Hebrew, Arabic, Syriac, Thaana, N'Ko
  [0x0900, 0x0dff], // Devanagari, Bengali, Gurmukhi … Sinhala
  [0x0e00, 0x0fff], // Thai, Lao, Tibetan
  [0x1000, 0x109f], // Myanmar
  [0x10a0, 0x11ff], // Georgian, Hangul Jamo
  [0x1e00, 0x1fff], // Greek extended
  [0x3000, 0x9fff], // CJK, kana
  [0xac00, 0xd7af], // Hangul syllables
  [0xf900, 0xfaff], // CJK compatibility
  [0x20000, Infinity], // CJK extension planes
];

function isDenseScript(code: number): boolean {
  return DENSE_SCRIPT_RANGES.some(([lower, upper]) => code >= lower && code <= upper);
}
