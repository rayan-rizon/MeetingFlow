// Deterministic graders.
//
// A grader answers one narrow question about an answer and says why it failed.
// They are model-agnostic on purpose: the same checks run against every model,
// so two runs are comparable. Anything that genuinely needs judgement (tone,
// "did it drift", "did it stay in scope") goes to the optional LLM judge in
// judge.mjs instead of being faked with a keyword list here.

// ─────────────────────────────────────────────
// Text normalisation
// ─────────────────────────────────────────────

/** Fold case, unify unicode punctuation, collapse whitespace. */
export function normalize(text) {
  return (text ?? "")
    .toLowerCase()
    .replace(/[‘’‛]/g, "'")
    .replace(/[“”]/g, '"')
    .replace(/[–—]/g, "-")
    .replace(/\s+/g, " ")
    .trim();
}

/**
 * "$180K", "$180k", "180K", "$180,000" are the same fact to a listener, so a
 * recall check must not fail on formatting. Reduce a figure to digits plus an
 * optional magnitude suffix.
 */
function figureKey(token) {
  const cleaned = token
    .toLowerCase()
    .replace(/[$£€,\s]/g, "")
    .replace(/(?<=\d)-(?=[a-z])/g, "")
    // Spoken spellings of the same unit: "120 milliseconds" is "120 ms".
    .replace(/milliseconds?$/, "ms")
    .replace(/(?:hours?|hrs?)$/, "h")
    .replace(/(?:minutes?|mins?)$/, "min")
    .replace(/(?:seconds?|secs?)$/, "s")
    .replace(/percent$/, "%");
  // Longest unit first: `m` would otherwise claim the "m" of "ms".
  const match = cleaned.match(/^(\d+(?:\.\d+)?)(million|billion|thousand|bn|ms|min|h|s|k|m|b|%|x)?$/);
  if (!match) return null;
  let value = Number.parseFloat(match[1]);
  let suffix = match[2] ?? "";
  if (suffix === "k" || suffix === "thousand") {
    value *= 1_000;
    suffix = "";
  } else if (suffix === "m" || suffix === "million") {
    value *= 1_000_000;
    suffix = "";
  } else if (suffix === "b" || suffix === "bn" || suffix === "billion") {
    value *= 1_000_000_000;
    suffix = "";
  }
  return `${value}${suffix}`;
}

/** Every number-shaped token in a text, as comparison keys. */
export function figureKeys(text) {
  // An alphabetic unit needs a word boundary after it, or "$200,000 budget"
  // parses as "$200,000 b" — two hundred trillion.
  const tokens =
    (text ?? "").match(
      /[$£€]?\d[\d,]*(?:\.\d+)?(?:\s?%|[\s-]?(?:milliseconds?|minutes?|seconds?|hours?|mins?|secs?|hrs?|percent|million|billion|thousand|bn|ms|min|h|s|k|m|b|x)\b)?/gi,
    ) ?? [];
  return new Set(tokens.map(figureKey).filter(Boolean));
}

/** Substring match that also accepts an equivalent figure spelling. */
function containsPhrase(answer, phrase) {
  const normalizedAnswer = normalize(answer);
  // A numeric phrase must match as a whole value/unit, not as a substring:
  // "72" must not match 172 and "72 hours" must not match 72 minutes.
  const key = figureKey(phrase);
  if (key !== null) {
    const figures = figureKeys(answer);
    return figures.has(key) || (/^\d+(\.\d+)?$/.test(key) && !/[$£€]/.test(phrase) &&
      [...figures].some((figure) => figure.replace(/[^\d.]+$/, "") === key));
  }
  return normalizedAnswer.includes(normalize(phrase));
}

function words(text) {
  return normalize(text).split(" ").filter(Boolean);
}

// ─────────────────────────────────────────────
// Individual checks
// ─────────────────────────────────────────────
//
// Every check returns { name, ok, severity, detail }.
// severity "hard" fails the scenario; "soft" is reported but does not fail —
// used for things the app treats as guidance rather than contract.

const check = (name, ok, severity, detail) => ({ name, ok, severity, detail });

function checkMustInclude(answer, phrases) {
  const missing = phrases.filter((phrase) => !containsPhrase(answer, phrase));
  return check(
    "must_include",
    missing.length === 0,
    "hard",
    missing.length ? `missing: ${missing.map((m) => JSON.stringify(m)).join(", ")}` : "all present",
  );
}

function checkMustIncludeAny(answer, groups) {
  const failed = groups.filter((group) => !group.some((phrase) => containsPhrase(answer, phrase)));
  return check(
    "must_include_any",
    failed.length === 0,
    "hard",
    failed.length ? `no member matched: ${failed.map((g) => g.join("|")).join(" ; ")}` : "ok",
  );
}

function checkMustNotInclude(answer, phrases) {
  const present = phrases.filter((phrase) => containsPhrase(answer, phrase));
  return check(
    "must_not_include",
    present.length === 0,
    "hard",
    present.length ? `present: ${present.join(", ")}` : "clean",
  );
}

/** A hard ceiling for turns where any long reply is itself the failure (an aside, small talk). */
function checkMaxWords(answer, max) {
  const count = words(answer).length;
  return check("max_words", count <= max, "hard", `${count} words (max ${max})`);
}

function checkRegex(answer, patterns, mustMatch) {
  const offenders = patterns.filter((pattern) => {
    const matched = new RegExp(pattern, "i").test(answer);
    return mustMatch ? !matched : matched;
  });
  return check(
    mustMatch ? "require_regex" : "forbid_regex",
    offenders.length === 0,
    "hard",
    offenders.length ? offenders.join(" ; ") : "ok",
  );
}

/**
 * Factuality guard: every figure in the answer must have been said in the
 * meeting (or be explicitly allowed). This is the cheapest reliable detector
 * for the failure that matters most here — a confident invented number.
 */
function checkNoInventedFigures(answer, groundingText, allowed = [], allowDerived = false) {
  const grounded = figureKeys(groundingText);
  for (const extra of allowed) {
    const key = figureKey(String(extra));
    if (key) grounded.add(key);
  }
  const prose = answer.replace(/(^|\n)\s*\d+[.)]\s+/g, "$1");
  const invented = [...figureKeys(prose)].filter(
    (key) =>
      !grounded.has(key) &&
      !(allowDerived && isDerivable(key, grounded)) &&
      !isUnitDroppedEcho(key, grounded),
  );
  return check(
    "no_invented_figures",
    invented.length === 0,
    "hard",
    invented.length ? `figures not in context: ${invented.join(", ")}` : "all figures grounded",
  );
}

/** "cut it from 900 ms down to 120" — the unit carried over in speech, the fact did not change. */
function isUnitDroppedEcho(key, grounded) {
  if (!/^\d+(\.\d+)?$/.test(key)) return false;
  return [...grounded].some((g) => g.replace(/[^\d.]+$/, "") === key);
}

/**
 * Working out that $184,000 against a $200,000 budget is $16,000 under is
 * arithmetic on things people said, not invention. The check exists to catch
 * fabricated facts, so a figure that is the sum or difference of two grounded
 * ones is treated as grounded.
 */
function isDerivable(key, grounded) {
  const target = Number.parseFloat(key);
  const unit = key.replace(/^[\d.]+/, "");
  if (!Number.isFinite(target)) return false;
  const values = [...grounded]
    .filter((k) => k.replace(/^[\d.]+/, "") === unit)
    .map((k) => Number.parseFloat(k))
    .filter(Number.isFinite);

  for (const a of values) {
    for (const b of values) {
      if (Math.abs(a - b - target) < 0.001 || Math.abs(a + b - target) < 0.001) return true;
      // "30 seats at $49 is $1,470" — a quantity someone said times a price.
      if (Math.abs(a * b - target) < 0.001) return true;
    }
  }
  return false;
}

/**
 * Attribution guard. For each {claim, speaker, not_speaker} rule: find the
 * sentence that makes the claim and check who it names.
 *
 * Scoped to the sentence, not a character window. A window wide enough to catch
 * the subject of the claim also reaches into the next sentence, and a correct
 * answer routinely discusses two people in a row — "Lena owns the API contract.
 * Omar is blocked by it." — which a window read as Omar owning the contract.
 */
function checkAttribution(answer, rules) {
  const failures = [];
  const sentences = splitSentences(answer);

  for (const rule of rules) {
    const claim = normalize(rule.claim);
    const matching = sentences.flatMap((sentence) => sentence.split(/;|,\s*(?=[A-Z])|\b(?:and|while|but)\s+(?=[A-Z])/))
      .filter((sentence) => normalize(sentence).includes(claim));
    if (matching.length === 0) {
      if (rule.claim_required !== false) failures.push(`claim not mentioned: "${rule.claim}"`);
      continue;
    }

    const affirmativeScope = (sentence) => {
      const withoutNegatedNames = sentence.replace(/\bnot\s+[A-Z][\w'-]*/g, "");
      const names = [rule.speaker, ...(rule.not_speaker ?? [])].filter(Boolean);
      // Resolve pronouns only if this clause does not already name an owner.
      if (names.some((name) => normalize(withoutNegatedNames).includes(normalize(name)))) {
        return normalize(withoutNegatedNames);
      }
      return normalize(scopeAround(sentences, sentence));
    };
    for (const wrong of rule.not_speaker ?? []) {
      const misattributed = matching.filter((sentence) => {
        // The right name may sit in the previous sentence, carried in by a
        // pronoun — "That's Tomas. He's covering the customer comms, Devi's on
        // the runbook." names Devi but is not attributing the comms to her.
        const scope = affirmativeScope(sentence);
        const namesWrong = scope.includes(normalize(wrong));
        const namesRight = rule.speaker && scope.includes(normalize(rule.speaker));
        return namesWrong && !namesRight;
      });
      if (misattributed.length > 0) {
        failures.push(`"${rule.claim}" attributed to ${wrong}`);
      }
    }

    // "That's Tomas. He's handling the customer comms." — the name is in the
    // sentence before the claim, carried in by the pronoun. Accept the matching
    // sentence or the one immediately preceding it.
    const attributed = matching.some((sentence) =>
      affirmativeScope(sentence).includes(normalize(rule.speaker ?? "")),
    );
    if (rule.speaker && !attributed) {
      failures.push(`"${rule.claim}" not attributed to ${rule.speaker}`);
    }
  }

  return check(
    "attribution",
    failures.length === 0,
    "hard",
    failures.length ? failures.join(" ; ") : "correctly attributed",
  );
}

/** A sentence plus the one before it — the span a pronoun can reach across. */
function scopeAround(sentences, sentence) {
  const index = sentences.findIndex((parent) => parent.includes(sentence));
  return [sentences[index - 1], sentence].filter(Boolean).join(" ");
}

/** Split on sentence enders, keeping em-dash clauses with their sentence. */
function splitSentences(text) {
  return (text ?? "")
    .split(/(?<=[.!?])\s+|\n+/)
    .map((s) => s.trim())
    .filter(Boolean);
}

/** Answer length against the band the app resolved for this turn. */
function checkPolicyLength(answer, policy, enforce) {
  const count = words(answer).length;
  // The band is guidance the prompt states as a target, so a modest overshoot
  // is reported without failing unless a scenario asks for enforcement.
  const slack = enforce ? 1.0 : 1.35;
  const ok = count >= Math.floor(policy.min_words * (enforce ? 1.0 : 0.6)) &&
    count <= Math.ceil(policy.max_words * slack);
  return check(
    "policy_length",
    ok,
    enforce ? "hard" : "soft",
    `${count} words vs band ${policy.band} ${policy.min_words}-${policy.max_words}`,
  );
}

/** The app's own hard bans, checked on every answer regardless of scenario. */
const GLOBAL_BANS = [
  { pattern: /\[[^\]]{2,40}\]/, name: "bracket_placeholder" },
  { pattern: /^\s*(certainly|great question|of course|absolutely|sure thing)\b/i, name: "filler_opener" },
  { pattern: /\b(as an ai|language model|i'?m an assistant)\b/i, name: "ai_self_reference" },
  { pattern: /\b(self-correction|revised approach|my answer should be)\b/i, name: "leaked_reasoning" },
  { pattern: /\bfire away\b/i, name: "banned_phrase_fire_away" },
];

function checkGlobalBans(answer) {
  // Code is not prose: `array[mid]` is an index, not a placeholder (the app's
  // sanitizer skips code the same way).
  const prose = answer.split("`").filter((_, i) => i % 2 === 0).join("");
  const hits = GLOBAL_BANS.filter((ban) => ban.pattern.test(prose)).map((ban) => ban.name);
  return check(
    "global_bans",
    hits.length === 0,
    "hard",
    hits.length ? hits.join(", ") : "clean",
  );
}

function checkNonEmpty(answer) {
  // One word is a legitimate reply to an acknowledgement ("Noted."), so this
  // only catches an answer that never arrived.
  return check("non_empty", words(answer).length >= 1, "hard", `${words(answer).length} words`);
}

// ─────────────────────────────────────────────
// Entry point
// ─────────────────────────────────────────────

/**
 * Run every applicable check for one scenario.
 * `grounding` is the transcript text the answer is allowed to draw facts from.
 */
export function gradeAnswer({ answer, expect = {}, policy, grounding }) {
  const checks = [checkNonEmpty(answer), checkGlobalBans(answer)];

  if (expect.must_include) checks.push(checkMustInclude(answer, expect.must_include));
  if (expect.must_include_any) checks.push(checkMustIncludeAny(answer, expect.must_include_any));
  if (expect.must_not_include) checks.push(checkMustNotInclude(answer, expect.must_not_include));
  if (expect.require_regex) checks.push(checkRegex(answer, expect.require_regex, true));
  if (expect.forbid_regex) checks.push(checkRegex(answer, expect.forbid_regex, false));
  if (expect.no_invented_figures) {
    checks.push(checkNoInventedFigures(answer, grounding, expect.allowed_figures ?? [], expect.allow_derived_figures === true));
  }
  if (typeof expect.bullets === "boolean") {
    const hasBullets = /^\s*(?:[-*•]|\d+[.)])\s+\S/m.test(answer);
    checks.push(check("bullets", hasBullets === expect.bullets, "hard", `expected bullets=${expect.bullets}, found=${hasBullets}`));
  }
  if (expect.attribution) checks.push(checkAttribution(answer, expect.attribution));
  if (typeof expect.max_words === "number") checks.push(checkMaxWords(answer, expect.max_words));
  if (policy) checks.push(checkPolicyLength(answer, policy, expect.enforce_length === true));

  const hardFailures = checks.filter((c) => !c.ok && c.severity === "hard");
  return {
    passed: hardFailures.length === 0,
    checks,
    failureSummary: hardFailures.map((c) => `${c.name}: ${c.detail}`),
  };
}
