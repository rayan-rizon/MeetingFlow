// Words the transcriber should expect: the user's name, the target company
// and distinctive terms from the job description and résumé. The clients build
// the list (shared/crates/core/src/stt_vocabulary.rs) and send each term as a
// repeated `keyterm` query parameter; the relay hands them to Soniox as
// `context.terms`. Deepgram lanes never get them (index.ts says why).
//
// They come from the client, so they are re-validated here: bounded count and
// length, and only characters a spoken word can contain. A term that fails is
// dropped, never the socket — vocabulary is a hint, not a requirement.

/// Soniox bills context as input tokens once per stream; ten short terms keep
/// that near $0.0001 a stream, which the lease's cost buffer absorbs.
export const MAX_KEYTERMS = 10;
export const MAX_KEYTERM_CHARS = 40;

const ALLOWED = /^[\p{L}\p{M}\p{N}][\p{L}\p{M}\p{N} '’.+#&-]*$/u;

export function sanitizeKeyterms(values: readonly string[]): string[] {
  const out: string[] = [];
  const seen = new Set<string>();
  for (const value of values) {
    if (out.length >= MAX_KEYTERMS) break;
    const term = value.normalize("NFC").replace(/\s+/g, " ").trim();
    const length = [...term].length;
    if (length < 2 || length > MAX_KEYTERM_CHARS) continue;
    // `.NET` is the one shape allowed to open with punctuation.
    const body = term.startsWith(".") ? term.slice(1) : term;
    if (!ALLOWED.test(body)) continue;
    const key = term.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    out.push(term);
  }
  return out;
}

export function keytermsFromQuery(params: URLSearchParams): string[] {
  // Read a bounded number of raw values so a hostile URL cannot make the
  // sanitizer walk thousands of entries.
  return sanitizeKeyterms(params.getAll("keyterm").slice(0, MAX_KEYTERMS * 2));
}
