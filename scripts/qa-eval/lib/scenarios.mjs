import { readdirSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { join } from "node:path";
import { englishSettingsScenarios } from "./english-settings.mjs";
const DIR = fileURLToPath(new URL("../suites", import.meta.url));

function selectIds(scenarios, only) {
  const wanted = new Set(only.split(","));
  const available = new Set(scenarios.map((s) => s.id));
  if ([...wanted].some((id) => !available.has(id))) throw new Error("Unknown scenario ID selected");
  return scenarios.filter((s) => wanted.has(s.id));
}

function smoke(scenarios) {
  const ids = new Set(["dr-01", "dr-02", "dr-03", "dr-04", "dr-06", "sa-01", "sa-02", "cm-03", "eh-02", "rc-01", "rc-06", "ci-05"]);
  const settings = englishSettingsScenarios();
  for (const type of new Set(settings.map((s) => s.profile.meeting_type))) ids.add(settings.find((s) => s.profile.meeting_type === type).id);
  return scenarios.filter((s) => ids.has(s.id));
}

function readSuite(name) {
  if (name === "english-settings") return englishSettingsScenarios();
  return JSON.parse(readFileSync(join(DIR, `${name}.json`), "utf8"));
}

export function loadScenarios(args) {
  const names = [...readdirSync(DIR).filter((f) => f.endsWith(".json")).map((f) => f.slice(0, -5)), "english-settings"].sort();
  const selected = args.suites === "all" ? names : args.suites.split(",").map((f) => f.replace(/\.json$/, ""));
  if (selected.some((f) => !names.includes(f))) throw new Error("Unknown suite selected");
  let scenarios = selected.flatMap(readSuite);
  if (new Set(scenarios.map((s) => s.id)).size !== scenarios.length) throw new Error("Duplicate scenario IDs");
  if (args.only) return selectIds(scenarios, args.only);
  if (args.tier === "smoke" && args.suites === "all") scenarios = smoke(scenarios);
  if (!scenarios.length) throw new Error("No scenarios selected");
  return scenarios;
}
