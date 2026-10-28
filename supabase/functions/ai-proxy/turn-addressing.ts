// Who a meeting turn is addressed to, for the Jev route decision.
//
// Team meetings and lectures call on people by name. Without the listener's
// name the decision cannot tell "Rayan, how is the migration going?" from
// "Raj, can you tell support?", and the copilot drafts an answer for every
// question put to a colleague. Speech-to-text also respells an uncommon name a
// new way each time ("Rayan" as "Ryan" or "Brian"), and a model told to allow
// for that still treats the misspelling as someone else, so the spelling
// variants are found here, in code, and stated to the model as facts.
//
// Pure: no I/O.

/// Sentence openers one edit away from a short name ("And" / Andy, "All" / Ali).
const NOT_A_NAME = new Set([
  "and", "all", "but", "the", "how", "why", "what", "who", "can", "could", "okay", "yes",
  "yeah", "right", "great", "good", "thanks", "now", "well", "also", "then", "that",
  "this", "just", "even", "ever", "over", "alright", "before", "after", "one", "let's",
  "hey", "morning", "any", "are", "did", "does", "will", "would", "sorry", "sure", "so",
]);

/// Capitalized words that open a clause with a comma but are not names.
const NOT_A_VOCATIVE = new Set([
  ...NOT_A_NAME, "yep", "no", "nope", "ok", "cool", "nice", "perfect", "awesome",
  "excellent", "first", "second", "third", "hmm", "um", "uh", "oh", "ah", "like", "hi",
  "hello", "please", "interesting", "today", "tomorrow", "yesterday", "instead",
  "otherwise", "meanwhile", "again", "anyway", "however", "sir", "madam", "ma'am", "guys",
  "everyone", "everybody", "folks", "team", "fine", "wow", "there", "actually", "honestly",
  "basically", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday",
  "sunday", "january", "february", "march", "april", "may", "june", "july", "august",
  "september", "october", "november", "december", "mister", "doctor", "professor",
]);

/// The listener's first name, letters only, or null. Never prompt text.
export function listenerFirstName(raw: unknown): string | null {
  if (typeof raw !== "string") return null;
  const first = raw.trim().split(/\s+/)[0] ?? "";
  const clean = first.replace(/[^\p{L}\p{M}'’-]/gu, "").slice(0, 30);
  return /\p{L}.*\p{L}/u.test(clean) ? clean : null;
}

/// Optimal string alignment distance (Levenshtein plus adjacent swaps).
function editDistance(a: string, b: string): number {
  const d: number[][] = Array.from({ length: a.length + 1 }, (_, i) => [i, ...Array(b.length).fill(0)]);
  for (let j = 1; j <= b.length; j++) d[0][j] = j;
  for (let i = 1; i <= a.length; i++) {
    for (let j = 1; j <= b.length; j++) {
      const cost = a[i - 1] === b[j - 1] ? 0 : 1;
      d[i][j] = Math.min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost);
      if (i > 1 && j > 1 && a[i - 1] === b[j - 2] && a[i - 2] === b[j - 1]) {
        d[i][j] = Math.min(d[i][j], d[i - 2][j - 2] + 1);
      }
    }
  }
  return d[a.length][b.length];
}

/// Is `word` the listener's name as speech-to-text might spell it: exact, one
/// edit away (two for names of six letters or more), or a short or long form?
export function soundsLikeName(word: string, name: string): boolean {
  const low = word.toLowerCase().replace(/['’-]+$/, "");
  const want = name.toLowerCase();
  if (low === want) return true;
  if (low.length < 3 || NOT_A_NAME.has(low)) return false;
  const affix = Math.min(low.length, want.length) >= 3 && (low.startsWith(want) || want.startsWith(low));
  return affix || editDistance(low, want) <= (Math.max(low.length, want.length) >= 6 ? 2 : 1);
}

/// Capitalized words in `texts` that are spellings of the listener's name
/// other than the name itself.
export function nameSpellingsIn(texts: readonly string[], name: string): string[] {
  const found = new Map<string, string>();
  for (const text of texts) {
    for (const match of String(text ?? "").matchAll(/\p{Lu}[\p{L}\p{M}'’-]*/gu)) {
      const word = match[0].replace(/['’-]+$/, "");
      const low = word.toLowerCase();
      if (low === name.toLowerCase() || found.has(low)) continue;
      if (soundsLikeName(word, name)) found.set(low, word);
    }
  }
  return [...found.values()].slice(0, 4);
}

/// Names the text calls on someone by: a capitalized word followed by a comma
/// at the start of a sentence or clause or after a greeting or thanks —
/// "Raj, can you…", "Before we finish, Alex, can you…", "Thanks Raj, can you…".
export function addressedNamesIn(text: string): string[] {
  const out: string[] = [];
  const re =
    /(?:^|[.?!,;:]\s+|\b(?:[Tt]hanks|[Tt]hank you|[Oo]kay|[Ss]o|[Aa]nd|[Hh]i|[Hh]ey|[Ww]ell|[Nn]ow|[Aa]lright|[Rr]ight|[Gg]reat)\s+)(\p{Lu}[\p{L}\p{M}'’-]{2,})(?=\s*,)/gu;
  for (const match of String(text ?? "").matchAll(re)) {
    const word = match[1];
    if (NOT_A_VOCATIVE.has(word.toLowerCase()) || /ly$/i.test(word)) continue;
    if (!out.includes(word)) out.push(word);
  }
  return out;
}

export type TurnAddressing = {
  /// The listener's first name, or null when the app does not know it.
  listener: string | null;
  /// Other spellings of that name found in the conversation.
  listenerSpellings: string[];
  /// Whether the turn calls on the listener by name (any spelling).
  addressesListener: boolean;
  /// People other than the listener the turn calls on by name.
  addressesOthers: string[];
};

export function turnAddressing(
  transcript: string,
  recentTexts: readonly string[],
  rawListenerName: unknown,
): TurnAddressing {
  const listener = listenerFirstName(rawListenerName);
  const addressed = addressedNamesIn(transcript);
  if (!listener) {
    return { listener: null, listenerSpellings: [], addressesListener: false, addressesOthers: addressed };
  }
  const listenerSpellings = nameSpellingsIn([transcript, ...recentTexts], listener);
  const isListener = (word: string) => soundsLikeName(word, listener);
  return {
    listener,
    listenerSpellings,
    addressesListener: addressed.some(isListener),
    addressesOthers: addressed.filter((word) => !isListener(word)),
  };
}

/// The addressing facts as the decision's state fields. Always present, with
/// neutral values when nothing is known, so the state keeps one shape.
export function addressingState(addressing: TurnAddressing): Record<string, string> {
  const spellings = addressing.listenerSpellings.length
    ? ` (speech-to-text also wrote it as ${addressing.listenerSpellings.join(", ")})`
    : "";
  return {
    listener_name: addressing.listener ? `${addressing.listener}${spellings}` : "(unknown)",
    addressed_by_name: addressing.addressesListener
      ? addressing.addressesOthers.length
        ? `the listener and ${addressing.addressesOthers.join(", ")}`
        : "the listener"
      : addressing.addressesOthers.length
      ? `${addressing.addressesOthers.join(", ")}, not the listener`
      : "(nobody by name)",
  };
}
