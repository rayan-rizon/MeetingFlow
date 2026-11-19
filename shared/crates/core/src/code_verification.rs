//! Running a solution against the examples shown on screen.
//!
//! The solver used to *say* its code matched each example ("returns [0,1] ✓").
//! That was the model tracing its own code by hand, and a confident hand trace
//! is exactly how an off-by-one reaches an interview. For Python and
//! JavaScript the examples are now run for real, and the panel says which it is.
//!
//! The split keeps Mac and Windows identical: this module decides *what* to run
//! (a self-contained script), whether it is safe to run, and what the output
//! means. A platform adapter only finds an interpreter, writes the file, starts
//! it with a time limit in an empty folder, and hands back what happened.
//!
//! The code comes from a model that read a screenshot, so it is treated as
//! untrusted: a hostile problem statement could ask for `os.system`. Defence in
//! depth, none of it relying on the model behaving: a static scan refuses code
//! that imports outside a small allowlist or reaches for the usual escape hatches
//! (nothing is run), the harness strips dangerous builtins and guards imports,
//! and adapters add a wall-clock limit, a scrubbed environment and an empty
//! working folder.

use crate::code_analysis::CodeSolution;
use regex::Regex;
use serde_json::Value;
use std::sync::OnceLock;

/// Wall-clock budget for one run, interpreter start-up included.
pub const RUN_TIMEOUT_SECS: u32 = 5;
const MAX_TESTS: usize = 8;
const MAX_TEST_CHARS: usize = 400;
const MARKER: &str = "@@MFV ";
const SEPARATOR: &str = " ==> ";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Runtime {
    Python,
    JavaScript,
}

impl Runtime {
    fn from_language(language: &str) -> Option<Self> {
        match language.trim().to_lowercase().as_str() {
            "python" | "python3" | "py" => Some(Runtime::Python),
            "javascript" | "js" | "node" | "nodejs" => Some(Runtime::JavaScript),
            _ => None,
        }
    }
}

/// What an adapter should execute.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct VerificationPlan {
    /// `"python"` or `"node"`: which interpreter the adapter must find.
    pub interpreter: String,
    /// Name to give the script inside the empty working folder.
    pub file_name: String,
    /// The whole script, solution and checks included.
    pub source: String,
    pub timeout_secs: u32,
}

/// What happened when an adapter ran a [`VerificationPlan`].
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct VerificationRun {
    /// What ran it, as the interpreter reports it ("Python 3.12.4").
    pub toolchain: String,
    pub exit_code: i32,
    pub stdout: String,
    pub stderr: String,
    pub timed_out: bool,
}

/// The `TESTS:` block of the solution prompt. Empty for a language that is not
/// run, so those requests do not pay for lines nothing will read.
pub(crate) fn tests_prompt_block(language: &str) -> String {
    let (name, example) = match Runtime::from_language(language) {
        Some(Runtime::Python) => ("Python", "Solution().twoSum([2,7,11,15], 9) ==> [0, 1]"),
        Some(Runtime::JavaScript) => ("JavaScript", "new Solution().twoSum([2,7,11,15], 9) ==> [0, 1]"),
        None => return String::new(),
    };
    format!(
        "TESTS:\n\
         - one runnable line per example shown on screen, written CALL ==> EXPECTED. CALL is one {name} expression that calls your code the way the example does (create a class inline). EXPECTED is that example's expected output as a {name} literal. Example: {example}\n\
         - write \"- none\" if the examples cannot be plain expressions (linked lists, trees, in-place edits, stdin)\n"
    )
}

/// One check: the expression to evaluate and the value it must produce.
struct Check {
    call: String,
    expected: String,
}

fn checks_of(solution: &CodeSolution) -> Vec<Check> {
    solution
        .tests
        .iter()
        .filter_map(|line| {
            let line = line.trim().trim_matches('`').trim();
            let (call, expected) = line.rsplit_once(SEPARATOR)?;
            let (call, expected) = (call.trim(), expected.trim());
            let usable = !call.is_empty()
                && !expected.is_empty()
                && call.chars().count() <= MAX_TEST_CHARS
                && expected.chars().count() <= MAX_TEST_CHARS
                && !call.contains('\n')
                && !expected.contains('\n');
            usable.then(|| Check { call: call.to_string(), expected: expected.to_string() })
        })
        .take(MAX_TESTS)
        .collect()
}

// ─────────────────────────────────────────────
// MARK: - Safety scan
// ─────────────────────────────────────────────

/// Modules a Python solution may import: the standard-library pieces interview
/// problems use, none of which reach the disk, the network or other processes.
const PYTHON_ALLOWED: [&str; 24] = [
    "math", "collections", "heapq", "itertools", "functools", "bisect", "typing", "re", "string", "operator",
    "copy", "random", "decimal", "fractions", "statistics", "dataclasses", "enum", "abc", "array", "numbers",
    "sortedcontainers", "datetime", "time", "__future__",
];

fn python_import_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"(?m)^\s*(?:from\s+([\w.]+)\s+import|import\s+([\w.,\s]+?))\s*(?:#.*)?$").unwrap())
}

fn python_danger_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(concat!(
            // Dunder routes out of the sandbox.
            r"__import__|__subclasses__|__globals__|__builtins__|__loader__|__spec__|__code__|__bases__|__mro__|__getattribute__",
            // Builtins that read, write or run anything; matched as calls so a
            // variable called `open` (a bracket stack) is left alone.
            r"|\b(?:exec|eval|compile|open|input|breakpoint|globals|locals|vars|getattr|setattr|delattr|memoryview)\s*\(",
            // Modules that reach outside the process.
            r"|\b(?:os|sys|subprocess|socket|ctypes|importlib|shutil|pathlib|pickle|marshal|threading|multiprocessing)\b",
            // An allowed module's private attributes (`random._os`).
            r"|\b(?:random|collections|re|string|functools|itertools|typing|dataclasses|enum|decimal|fractions|statistics|datetime|time|copy|operator|abc|array|numbers)\s*\.\s*_\w*",
        ))
        .unwrap()
    })
}

fn javascript_danger_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(
            r#"\b(?:process|require|import|eval|Function|globalThis|global|child_process|fetch|XMLHttpRequest|WebAssembly|Atomics|SharedArrayBuffer|setTimeout|setInterval|setImmediate|queueMicrotask)\b|__proto__|\.\s*constructor\b|\[\s*['"`]constructor"#,
        )
        .unwrap()
    })
}

/// Why this code must not be run, or `None` when it may.
fn refusal(runtime: Runtime, code: &str, checks: &[Check]) -> Option<String> {
    let mut text = code.to_string();
    for check in checks {
        text.push('\n');
        text.push_str(&check.call);
        text.push('\n');
        text.push_str(&check.expected);
    }
    match runtime {
        Runtime::Python => {
            for capture in python_import_re().captures_iter(&text) {
                let modules = capture.get(1).or_else(|| capture.get(2)).map(|m| m.as_str()).unwrap_or("");
                for module in modules.split(',') {
                    let root = module.trim().split('.').next().unwrap_or("").trim();
                    if !root.is_empty() && !PYTHON_ALLOWED.contains(&root) {
                        return Some(format!("imports {root}"));
                    }
                }
            }
            python_danger_re().find(&text).map(|found| format!("uses {}", found.as_str()))
        }
        Runtime::JavaScript => javascript_danger_re().find(&text).map(|found| format!("uses {}", found.as_str())),
    }
}

// ─────────────────────────────────────────────
// MARK: - Planning
// ─────────────────────────────────────────────

/// The script to run for this solution, or `None` when it cannot or must not be
/// run: a language without an interpreter here, no runnable checks, or code
/// that fails the safety scan. `None` leaves the model's hand-traced checks as
/// they are.
#[uniffi::export]
pub fn plan_code_verification(solution: CodeSolution) -> Option<VerificationPlan> {
    let runtime = Runtime::from_language(&solution.language)?;
    let code = solution.code.trim();
    if code.is_empty() || !solution.verified_by.is_empty() {
        return None;
    }
    let checks = checks_of(&solution);
    if checks.is_empty() || refusal(runtime, code, &checks).is_some() {
        return None;
    }
    let pairs: Vec<[&str; 2]> = checks.iter().map(|check| [check.call.as_str(), check.expected.as_str()]).collect();
    let code_json = serde_json::to_string(code).ok()?;
    let checks_json = serde_json::to_string(&pairs).ok()?;
    let (interpreter, file_name, template) = match runtime {
        Runtime::Python => ("python", "check.py", PYTHON_HARNESS),
        Runtime::JavaScript => ("node", "check.js", JAVASCRIPT_HARNESS),
    };
    Some(VerificationPlan {
        interpreter: interpreter.to_string(),
        file_name: file_name.to_string(),
        source: fill_harness(template, &code_json, &checks_json)?,
        timeout_secs: RUN_TIMEOUT_SECS,
    })
}

/// Fills the harness template in ONE pass. Chained `replace` calls would
/// rescan text already substituted, so a solution containing the literal
/// `__CHECKS__` would have the checks JSON (unescaped quotes included) spliced
/// into its own string literal and run as harness code, outside the static scan.
fn fill_harness(template: &str, code_json: &str, checks_json: &str) -> Option<String> {
    let (before, rest) = template.split_once("__CODE__")?;
    let (middle, after) = rest.split_once("__CHECKS__")?;
    Some(format!("{before}{code_json}{middle}{checks_json}{after}"))
}

// ─────────────────────────────────────────────
// MARK: - Reading the result
// ─────────────────────────────────────────────

fn shorten(text: &str, limit: usize) -> String {
    let flat: String = text.split_whitespace().collect::<Vec<_>>().join(" ");
    if flat.chars().count() <= limit {
        flat
    } else {
        let mut cut: String = flat.chars().take(limit.saturating_sub(1)).collect();
        cut.push('…');
        cut
    }
}

fn text_of(value: &Value, key: &str) -> String {
    value.get(key).and_then(Value::as_str).unwrap_or("").to_string()
}

/// Folds a run into the solution: `checks` become what actually happened and
/// `verified_by` names the interpreter. Returns the solution unchanged when the
/// run proves nothing (the interpreter crashed, the guard refused an import, or
/// every check was itself malformed), so a harness problem never shows up as a
/// failing solution.
#[uniffi::export]
pub fn finish_code_verification(solution: CodeSolution, run: VerificationRun) -> CodeSolution {
    let checks = checks_of(&solution);
    let results: Vec<Value> = run
        .stdout
        .lines()
        .filter_map(|line| line.trim().strip_prefix(MARKER.trim_end()))
        .filter_map(|json| serde_json::from_str::<Value>(json.trim()).ok())
        .collect();

    if results.iter().any(|result| result.get("blocked").is_some()) {
        return solution;
    }

    let mut lines: Vec<String> = Vec::new();
    let mut counted = 0usize;
    let mut seen = 0usize;

    if let Some(fatal) = results.iter().find_map(|result| result.get("fatal").and_then(Value::as_str)) {
        lines.push(format!("✗ The code did not run: {}", shorten(fatal, 140)));
        counted = checks.len().max(1);
    } else {
        for result in &results {
            let Some(index) = result.get("i").and_then(Value::as_u64).map(|i| i as usize) else { continue };
            let Some(check) = checks.get(index) else { continue };
            seen += 1;
            let call = shorten(&check.call, 90);
            let got = shorten(&text_of(result, "got"), 70);
            let want = shorten(&text_of(result, "want"), 70);
            match text_of(result, "status").as_str() {
                "pass" => {
                    counted += 1;
                    lines.push(format!("✓ {call} → {got}"));
                }
                "reordered" => {
                    counted += 1;
                    lines.push(format!("≈ {call} → {got}, same items as expected {want} in a different order"));
                }
                "fail" => {
                    counted += 1;
                    lines.push(format!("✗ {call} → got {got}, expected {want}"));
                }
                "error" => {
                    counted += 1;
                    lines.push(format!("✗ {call} → {}", shorten(&text_of(result, "detail"), 100)));
                }
                // The expected value itself would not evaluate: the check was
                // malformed, which says nothing about the solution.
                _ => {}
            }
        }
        if run.timed_out {
            lines.push(format!("✗ Timed out after {RUN_TIMEOUT_SECS}s — the solution may be too slow"));
            counted = counted.max(1);
        }
        if seen == 0 && !run.timed_out {
            return solution;
        }
    }

    if counted == 0 {
        return solution;
    }
    let mut verified = solution;
    verified.checks = lines;
    verified.verified_by = format!("Ran with {}", run.toolchain.trim());
    verified
}

// ─────────────────────────────────────────────
// MARK: - Showing the result
// ─────────────────────────────────────────────

/// How one example came out when the code was run.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ExampleOutcome {
    Passed,
    Failed,
    /// Right items, different order: fine only if the problem accepts any order.
    Reordered,
    /// The run itself went wrong (did not start, timed out), not one example.
    Problem,
}

/// One example as the panel draws it: the call, what came back, what was expected.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ExampleResult {
    pub outcome: ExampleOutcome,
    pub call: String,
    pub got: String,
    pub expected: String,
    /// An error message when the call raised, or the reason for a [`ExampleOutcome::Problem`].
    pub detail: String,
}

/// The lines of a run, split into parts so no client re-parses text. Empty when
/// the solution was not run: its `checks` are then the model's own words.
#[uniffi::export]
pub fn code_solution_example_results(solution: CodeSolution) -> Vec<ExampleResult> {
    if solution.verified_by.is_empty() {
        return Vec::new();
    }
    solution.checks.iter().map(|line| example_result(line)).collect()
}

fn example_result(line: &str) -> ExampleResult {
    let line = line.trim();
    let mark = line.chars().next().unwrap_or(' ');
    let body = line.trim_start_matches(|c: char| !c.is_alphanumeric() && c != '(' && c != '[' && c != '"' && c != '\'' && c != '{').trim();
    let problem = |detail: &str| ExampleResult {
        outcome: ExampleOutcome::Problem,
        call: String::new(),
        got: String::new(),
        expected: String::new(),
        detail: detail.to_string(),
    };
    let Some((call, rest)) = body.split_once(" → ") else {
        return problem(body);
    };
    let (call, rest) = (call.trim().to_string(), rest.trim());
    match mark {
        '✓' => ExampleResult { outcome: ExampleOutcome::Passed, call, got: rest.to_string(), expected: String::new(), detail: String::new() },
        '≈' => {
            let (got, expected) = rest.split_once(", same items as expected ").unwrap_or((rest, ""));
            let expected = expected.trim_end_matches(" in a different order");
            ExampleResult { outcome: ExampleOutcome::Reordered, call, got: got.to_string(), expected: expected.to_string(), detail: String::new() }
        }
        _ => match rest.strip_prefix("got ").and_then(|tail| tail.rsplit_once(", expected ")) {
            Some((got, expected)) => ExampleResult {
                outcome: ExampleOutcome::Failed, call, got: got.to_string(), expected: expected.to_string(), detail: String::new(),
            },
            None => ExampleResult {
                outcome: ExampleOutcome::Failed, call, got: String::new(), expected: String::new(), detail: rest.to_string(),
            },
        },
    }
}

/// What to tell the user when a plan could not run because its interpreter is
/// not installed, so both apps say the same thing.
#[uniffi::export]
pub fn verification_missing_interpreter_message(interpreter: String) -> String {
    match interpreter.as_str() {
        "python" => "Not run — install Python 3 to check examples".to_string(),
        "node" => "Not run — install Node.js to check examples".to_string(),
        _ => "Not run".to_string(),
    }
}

// ─────────────────────────────────────────────
// MARK: - Harnesses
// ─────────────────────────────────────────────

const PYTHON_HARNESS: &str = r#"import sys as _sys, json as _json, math as _math, builtins as _b
_CODE = __CODE__
_CHECKS = __CHECKS__
_OUT = _sys.stdout
class _Null:
    def write(self, s): return len(s)
    def flush(self): pass
def _emit(o):
    _OUT.write("@@MFV " + _json.dumps(o) + "\n"); _OUT.flush()
_ALLOWED = {"math","collections","heapq","itertools","functools","bisect","typing","re","string","operator","copy","random","decimal","fractions","statistics","dataclasses","enum","abc","array","numbers","sortedcontainers","datetime","time","__future__"}
_BLOCKED = {"open","exec","eval","compile","input","breakpoint","exit","quit","help","globals","locals","vars","getattr","setattr","delattr","memoryview"}
_real_import = _b.__import__
def _guard(name, globals=None, locals=None, fromlist=(), level=0):
    if globals is not None and globals.get("__name__") == "mf_solution" and level == 0:
        if name.split(".")[0] not in _ALLOWED:
            raise ImportError("blocked:" + name)
    return _real_import(name, globals, locals, fromlist, level)
_safe = {k: v for k, v in vars(_b).items() if k not in _BLOCKED}
_safe["__import__"] = _guard
_ns = {"__builtins__": _safe, "__name__": "mf_solution"}
for _m in ("math", "collections", "heapq", "itertools", "functools", "bisect"):
    _ns[_m] = _real_import(_m)
exec("from typing import *\nfrom collections import *\nfrom heapq import *\nfrom bisect import *\nfrom itertools import *\nfrom functools import *", _ns)
def _same(a, b):
    if isinstance(a, float) or isinstance(b, float):
        try: return _math.isclose(a, b, rel_tol=1e-6, abs_tol=1e-9)
        except TypeError: return False
    if isinstance(a, (list, tuple)) and isinstance(b, (list, tuple)):
        return len(a) == len(b) and all(_same(x, y) for x, y in zip(a, b))
    return a == b
def _canon(x):
    if isinstance(x, (list, tuple, set, frozenset)): return tuple(sorted((_canon(i) for i in x), key=repr))
    if isinstance(x, dict): return tuple(sorted(((repr(k), _canon(v)) for k, v in x.items()), key=repr))
    return x
def _show(x):
    t = repr(x)
    return t if len(t) < 200 else t[:199] + "…"
def _msg(e):
    return type(e).__name__ + ": " + str(e)[:160]
_sys.setrecursionlimit(6000)
_sys.stdout = _Null(); _sys.stderr = _Null()
try:
    exec(compile(_CODE, "solution", "exec"), _ns)
except BaseException as e:
    if isinstance(e, ImportError) and str(e).startswith("blocked:"):
        _emit({"blocked": str(e)[8:]})
    else:
        _emit({"fatal": _msg(e)})
    _OUT.flush(); _sys.exit(0)
for i, (call, expected) in enumerate(_CHECKS):
    try:
        want = eval(expected, _ns)
    except BaseException as e:
        _emit({"i": i, "status": "badcheck", "detail": _msg(e)}); continue
    try:
        got = eval(call, _ns)
    except BaseException as e:
        if isinstance(e, ImportError) and str(e).startswith("blocked:"):
            _emit({"blocked": str(e)[8:]}); break
        _emit({"i": i, "status": "error", "detail": _msg(e)}); continue
    if _same(got, want): status = "pass"
    elif _canon(got) == _canon(want): status = "reordered"
    else: status = "fail"
    _emit({"i": i, "status": status, "got": _show(got), "want": _show(want)})
_OUT.flush()
"#;

const JAVASCRIPT_HARNESS: &str = r#"const vm = require('vm');
const CODE = __CODE__;
const CHECKS = __CHECKS__;
const emit = (o) => process.stdout.write('@@MFV ' + JSON.stringify(o) + '\n');
const ctx = vm.createContext({});
const msg = (e) => String((e && e.name) || 'Error') + ': ' + String((e && e.message) || e).slice(0, 160);
const show = (t) => (t === undefined ? 'undefined' : t.length < 200 ? t : t.slice(0, 199) + '…');
const canon = (x) => Array.isArray(x) ? x.map(canon).map((v) => JSON.stringify(v)).sort().join('|')
  : (x && typeof x === 'object') ? Object.keys(x).sort().map((k) => k + ':' + canon(x[k])).join('|') : JSON.stringify(x);
const same = (a, b) => {
  if (typeof a === 'number' && typeof b === 'number') return Math.abs(a - b) <= 1e-9 + 1e-6 * Math.abs(b);
  if (Array.isArray(a) && Array.isArray(b)) return a.length === b.length && a.every((v, i) => same(v, b[i]));
  if (a && b && typeof a === 'object' && typeof b === 'object') {
    const ka = Object.keys(a).sort(), kb = Object.keys(b).sort();
    return ka.length === kb.length && ka.every((k, i) => k === kb[i] && same(a[k], b[k]));
  }
  return a === b;
};
const run = (src) => new vm.Script(src, { filename: 'solution' }).runInContext(ctx, { timeout: 3000 });
try {
  run('var console = { log() {}, error() {}, warn() {}, info() {}, debug() {} };');
  run(CODE);
} catch (e) {
  emit({ fatal: msg(e) });
  return;
}
CHECKS.forEach(([call, expected], i) => {
  let want, got, wantText, gotText;
  try { wantText = run('JSON.stringify((' + expected + '))'); want = wantText === undefined ? undefined : JSON.parse(wantText); }
  catch (e) { emit({ i, status: 'badcheck', detail: msg(e) }); return; }
  try { gotText = run('JSON.stringify((' + call + '))'); got = gotText === undefined ? undefined : JSON.parse(gotText); }
  catch (e) { emit({ i, status: 'error', detail: msg(e) }); return; }
  const status = same(got, want) ? 'pass' : canon(got) === canon(want) ? 'reordered' : 'fail';
  emit({ i, status, got: show(gotText), want: show(wantText) });
});
"#;

#[cfg(test)]
#[path = "code_verification_tests.rs"]
mod tests;
