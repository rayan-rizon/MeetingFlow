// Greedy covering array: verify every pair rather than sampling toggles by index.
export const SETTINGS = {
  meeting_type: ["interview", "business_meeting", "client_call", "presentation", "casual", "brainstorming"],
  tone: ["formal", "casual", "technical", "executive", "balanced"],
  length: ["concise", "detailed", "comprehensive"],
  use_bullet_points: [true, false], simple_language: [true, false],
};
export function pairKeys(row) {
  const entries = Object.entries(row);
  return entries.flatMap(([a, x], i) => entries.slice(i + 1).map(([b, y]) => JSON.stringify([a, x, b, y])));
}
export function settingsMatrix() {
  let rows = [{}];
  for (const [key, values] of Object.entries(SETTINGS)) rows = rows.flatMap((r) => values.map((v) => ({ ...r, [key]: v })));
  const uncovered = new Set(rows.flatMap(pairKeys));
  const selected = [];
  while (uncovered.size) {
    const best = rows.reduce((a, b) => pairKeys(b).filter((p) => uncovered.has(p)).length >
      pairKeys(a).filter((p) => uncovered.has(p)).length ? b : a);
    selected.push(best);
    for (const pair of pairKeys(best)) uncovered.delete(pair);
  }
  return selected;
}
export function englishSettingsScenarios() {
  return settingsMatrix().map((settings, i) => ({
    id: `es-${String(i + 1).padStart(2, "0")}`, criterion: "english_settings",
    title: `English ${settings.meeting_type} / ${settings.tone} / ${settings.length} / bullets=${settings.use_bullet_points} / simple=${settings.simple_language}`,
    profile: { ...settings, interview_language: "en", role: "Engineering Lead",
      resume_text: "I led the Helix reliability project. It reduced p95 latency from 900 milliseconds to 120 milliseconds.",
      extra_context: "Current meeting facts: Helix p95 latency improved from 900 milliseconds to 120 milliseconds. Ravi owns the final security review. It is still open. We cannot promise a launch date until that review is complete." },
    history: [{ speaker: "interviewer", text: "We are discussing Helix reliability. The latency work is finished, but Ravi's security review is still pending." }],
    turn: { speaker: "interviewer", text: "Explain what improved in Helix and what we need before promising a launch date.", intent: "question", category: "technical" },
    expect: { no_invented_figures: true, must_include_any: [["120 milliseconds", "120ms", "120 ms"], ["Ravi"], ["security review"]],
      forbid_regex: ["(?:launch|ship) (?:on|by) (?:Monday|Tuesday|Wednesday|Thursday|Friday)" ] },
    judge: { expectation: "Reply in English as the user. Preserve the 900-to-120ms improvement, Ravi's still-pending review and the condition before promising a date. Adapt to the meeting type, selected tone, resolved length, bullets and simple-language policy. Do not fabricate a date or completed review. Tone/format changes must never change these facts." },
  }));
}
