import { fileURLToPath } from "node:url";
const FLAGS = new Set(["dry", "no-sanitize", "mechanical-only"]);
const VALUES = new Set(["model", "judge", "suites", "only", "repeat", "concurrency", "out", "tier", "replay", "max-requests", "max-tokens", "max-cost-usd"]);

function readOptions(argv) {
  const options = {};
  for (let i = 0; i < argv.length; i++) {
    const token = argv[i];
    if (!token.startsWith("--")) throw new Error(`Expected --flag, got ${token}`);
    const name = token.slice(2);
    if (FLAGS.has(name)) { options[name] = true; continue; }
    if (!VALUES.has(name) || !argv[i + 1] || argv[i + 1].startsWith("--")) throw new Error(`Unknown flag or missing value: ${token}`);
    options[name] = argv[++i];
  }
  return options;
}

function positiveInteger(value, name) {
  const parsed = Number(value);
  if (!Number.isSafeInteger(parsed) || parsed < 1) throw new Error(`${name} must be a positive integer`);
  return parsed;
}

function validateRelease(args) {
  if (args.dry || args.tier !== "release") return;
  const violations = [args.repeat < 3, args["mechanical-only"], args.replay,
    args.only, args["no-sanitize"], args.suites !== "all"];
  if (violations.some(Boolean)) throw new Error("Release requires all suites, at least 3 repeats, sanitized output and a semantic judge; use smoke for partial/diagnostic runs");
}

function validateMode(args) {
  if (!["smoke", "release"].includes(args.tier)) throw new Error("tier must be smoke or release");
  if (args.replay && (args.judge || args.model)) throw new Error("Replay never calls a model; omit --model and --judge");
  const quality = !args.replay && !args.dry && !args["mechanical-only"];
  if (quality && !args.judge) throw new Error("Quality evaluation requires --judge <different-model>; use --mechanical-only for unverified rule diagnostics");
  validateRelease(args);
}

function currencyLimit(value) {
  if (value === undefined) return undefined;
  const parsed = Number(value);
  if (!Number.isFinite(parsed) || parsed <= 0) throw new Error("max-cost-usd must be positive");
  return parsed;
}

export function parseArgs(argv) {
  const options = readOptions(argv);
  const args = { concurrency: 4, repeat: options.tier === "release" ? 3 : 1,
    tier: "smoke", suites: "all", out: fileURLToPath(new URL("../reports", import.meta.url)),
    "max-requests": 80, "max-tokens": 250_000, ...options };
  for (const name of ["concurrency", "repeat", "max-requests", "max-tokens"]) args[name] = positiveInteger(args[name], name);
  args["max-cost-usd"] = currencyLimit(args["max-cost-usd"]);
  validateMode(args);
  return args;
}
