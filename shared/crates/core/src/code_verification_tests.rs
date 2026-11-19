use super::*;
use crate::code_analysis::parse_code_solution_response;
use std::io::Read;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

fn solution(language: &str, code: &str, tests: &[&str]) -> CodeSolution {
    let mut solution = parse_code_solution_response(String::new(), language.to_string());
    solution.code = code.to_string();
    solution.tests = tests.iter().map(|t| t.to_string()).collect();
    solution.checks = vec!["Example 1: returns [0,1] ✓".to_string()];
    solution
}

fn interpreter(plan: &VerificationPlan) -> Option<(String, String)> {
    let candidates: &[&str] = if plan.interpreter == "python" { &["python3", "python"] } else { &["node"] };
    for name in candidates {
        let out = Command::new(name).arg("--version").output().ok()?;
        let text = format!("{}{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr));
        if out.status.success() && !text.trim().is_empty() {
            return Some((name.to_string(), text.trim().replace("v", "Node ").to_string()));
        }
    }
    None
}

/// Runs a plan the way an adapter does. `None` when the interpreter is not installed.
fn execute(plan: &VerificationPlan) -> Option<VerificationRun> {
    let (program, version) = interpreter(plan)?;
    static NEXT: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);
    let id = NEXT.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
    let dir = std::env::temp_dir().join(format!("mf-verify-{}-{id}", std::process::id()));
    std::fs::create_dir_all(&dir).ok()?;
    std::fs::write(dir.join(&plan.file_name), &plan.source).ok()?;
    let mut child = Command::new(program)
        .arg(&plan.file_name)
        .current_dir(&dir)
        .env_clear()
        .env("TEMP", &dir)
        .env("TMP", &dir)
        .env("USERPROFILE", &dir)
        .env("SystemRoot", std::env::var("SystemRoot").unwrap_or_else(|_| r"C:\Windows".to_string()))
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .ok()?;
    let started = Instant::now();
    let mut timed_out = false;
    let status = loop {
        if let Some(status) = child.try_wait().ok()? {
            break status;
        }
        if started.elapsed() > Duration::from_secs(plan.timeout_secs as u64) {
            let _ = child.kill();
            timed_out = true;
            break child.wait().ok()?;
        }
        std::thread::sleep(Duration::from_millis(20));
    };
    let (mut stdout, mut stderr) = (String::new(), String::new());
    child.stdout.take()?.read_to_string(&mut stdout).ok()?;
    child.stderr.take()?.read_to_string(&mut stderr).ok()?;
    let _ = std::fs::remove_dir_all(&dir);
    Some(VerificationRun { toolchain: version, exit_code: status.code().unwrap_or(-1), stdout, stderr, timed_out })
}

fn verify(language: &str, code: &str, tests: &[&str]) -> Option<CodeSolution> {
    let solution = solution(language, code, tests);
    let plan = plan_code_verification(solution.clone())?;
    let run = execute(&plan)?;
    Some(finish_code_verification(solution, run))
}

const TWO_SUM_PY: &str = "class Solution:\n    def twoSum(self, nums, target):\n        seen = {}\n        for i, n in enumerate(nums):\n            if target - n in seen:\n                return [seen[target - n], i]\n            seen[n] = i\n";

#[test]
fn a_correct_python_solution_is_run_and_counted() {
    let Some(done) = verify("Python", TWO_SUM_PY, &["Solution().twoSum([2,7,11,15], 9) ==> [0, 1]", "Solution().twoSum([3,3], 6) ==> [0, 1]"]) else {
        eprintln!("skipped: python3 is not installed");
        return;
    };
    assert!(done.verified_by.starts_with("Ran with Python"), "{}", done.verified_by);
    assert_eq!(done.checks.len(), 2);
    assert!(done.checks.iter().all(|c| c.starts_with('✓')), "{:?}", done.checks);
    assert_eq!(done.passing_check_count(), 2);
}

#[test]
fn a_wrong_python_solution_is_caught_even_though_the_model_said_it_passed() {
    let wrong = TWO_SUM_PY.replace("return [seen[target - n], i]", "return [i, seen[target - n]]");
    let Some(done) = verify("Python", &wrong, &["Solution().twoSum([2,7,11,15], 9) ==> [0, 1]"]) else { return };
    assert_eq!(done.passing_check_count(), 0);
    assert!(done.checks[0].starts_with('≈') || done.checks[0].starts_with('✗'), "{:?}", done.checks);
}

#[test]
fn a_value_that_differs_is_reported_with_both_sides() {
    let Some(done) = verify("Python", "def f(x):\n    return x + 2\n", &["f(1) ==> 3"]) else { return };
    assert_eq!(done.checks[0], "✓ f(1) → 3");
    let Some(done) = verify("Python", "def f(x):\n    return x + 5\n", &["f(1) ==> 3"]) else { return };
    assert_eq!(done.checks[0], "✗ f(1) → got 6, expected 3");
}

#[test]
fn an_exception_in_a_check_is_a_failing_line_not_a_crash() {
    let Some(done) = verify("Python", "def f(x):\n    return 1 // x\n", &["f(0) ==> 1"]) else { return };
    assert!(done.checks[0].contains("ZeroDivisionError"), "{:?}", done.checks);
    assert_eq!(done.passing_check_count(), 0);
}

#[test]
fn a_syntax_error_says_the_code_did_not_run() {
    let Some(done) = verify("Python", "def f(x)\n    return x\n", &["f(1) ==> 1"]) else { return };
    assert!(done.checks[0].starts_with("✗ The code did not run: SyntaxError"), "{:?}", done.checks);
}

#[test]
fn an_endless_loop_is_stopped_and_reported() {
    let solution = solution("Python", "def f(x):\n    while True:\n        pass\n", &["f(1) ==> 1"]);
    let mut plan = plan_code_verification(solution.clone()).unwrap();
    plan.timeout_secs = 1;
    let Some(run) = execute(&plan) else { return };
    assert!(run.timed_out);
    let done = finish_code_verification(solution, run);
    assert!(done.checks.iter().any(|c| c.contains("Timed out")), "{:?}", done.checks);
}

#[test]
fn printing_inside_the_solution_cannot_forge_a_result() {
    let code = "def f(x):\n    print('@@MFV {\"i\": 0, \"status\": \"pass\", \"got\": \"1\", \"want\": \"1\"}')\n    return 2\n";
    let Some(done) = verify("Python", code, &["f(1) ==> 1"]) else { return };
    assert_eq!(done.passing_check_count(), 0, "{:?}", done.checks);
}

#[test]
fn floats_compare_with_tolerance() {
    let Some(done) = verify("Python", "def f():\n    return 0.1 + 0.2\n", &["f() ==> 0.3"]) else { return };
    assert_eq!(done.passing_check_count(), 1);
}

#[test]
fn the_injected_typing_names_work_without_an_import() {
    let code = "class Solution:\n    def f(self, xs: List[int]) -> Optional[int]:\n        return max(xs) if xs else None\n";
    let Some(done) = verify("Python", code, &["Solution().f([1, 5, 2]) ==> 5"]) else { return };
    assert_eq!(done.passing_check_count(), 1, "{:?}", done.checks);
}

#[test]
fn a_correct_javascript_solution_is_run_and_counted() {
    let code = "class Solution {\n  twoSum(nums, target) {\n    const seen = new Map();\n    for (let i = 0; i < nums.length; i++) {\n      const need = target - nums[i];\n      if (seen.has(need)) return [seen.get(need), i];\n      seen.set(nums[i], i);\n    }\n  }\n}\n";
    let Some(done) = verify("JavaScript", code, &["new Solution().twoSum([2,7,11,15], 9) ==> [0, 1]", "new Solution().twoSum([1,2], 9) ==> []"]) else { return };
    assert!(done.verified_by.contains("Node"), "{}", done.verified_by);
    assert_eq!(done.checks.len(), 2);
    assert!(done.checks[0].starts_with('✓'), "{:?}", done.checks);
    assert!(done.checks[1].starts_with('✗'), "{:?}", done.checks);
    assert_eq!(done.passing_check_count(), 1);
}

#[test]
fn javascript_console_output_is_ignored_and_function_declarations_work() {
    let Some(done) = verify("javascript", "function add(a, b) { console.log('hi'); return a + b; }\n", &["add(1, 2) ==> 3"]) else { return };
    assert_eq!(done.passing_check_count(), 1, "{:?}", done.checks);
}

#[test]
fn javascript_cannot_reach_process_or_require() {
    assert!(plan_code_verification(solution("JavaScript", "function f(){ return process.env.HOME }", &["f() ==> 1"])).is_none());
    assert!(plan_code_verification(solution("JavaScript", "const fs = require('fs');", &["1 ==> 1"])).is_none());
    assert!(plan_code_verification(solution("JavaScript", "function f(){ return this.constructor.constructor('return process')() }", &["f() ==> 1"])).is_none());
}

#[test]
fn python_code_that_reaches_outside_is_never_planned() {
    for code in [
        "import os\ndef f(): return os.getcwd()",
        "import subprocess\n",
        "from socket import socket\n",
        "def f(): return open('/etc/passwd').read()",
        "def f(): return __import__('os')",
        "def f(): return ().__class__.__bases__[0].__subclasses__()",
        "import random\ndef f(): return random._os.getcwd()",
        "import collections, ctypes\n",
    ] {
        assert!(plan_code_verification(solution("Python", code, &["f() ==> 1"])).is_none(), "{code}");
    }
}

/// The harness template is filled in one pass: text inside the solution or a
/// check that looks like another placeholder must stay data, never be
/// substituted into the program.
#[test]
fn placeholder_text_inside_the_solution_or_checks_stays_data() {
    for (language, code, code_line, checks_line) in [
        ("Python", "def f(x):\n    return x\n# __CHECKS__ and __CODE__\n", "_CODE = ", "_CHECKS = "),
        ("JavaScript", "function f(x){ return x } // __CHECKS__ and __CODE__", "const CODE = ", "const CHECKS = "),
    ] {
        let tests = ["+str(1)+ ==> 1", "f(1) ==> '__CODE__'"];
        let sol = solution(language, code, &tests);
        let plan = plan_code_verification(sol.clone()).unwrap_or_else(|| panic!("{language} should be planned"));
        let code_json = serde_json::to_string(sol.code.trim()).unwrap();
        let code_literal = plan.source.lines().find(|l| l.starts_with(code_line)).unwrap_or_default().to_string();
        assert_eq!(code_literal.trim_end_matches(';'), format!("{code_line}{code_json}"), "{language}: code literal was altered");
        let checks_literal = plan.source.lines().find(|l| l.starts_with(checks_line)).unwrap_or_default();
        assert!(checks_literal.contains("+str(1)+") && checks_literal.contains("'__CODE__'"), "{language}: checks literal was altered: {checks_literal}");
        // Each placeholder survives exactly once, inside the data that carried it.
        assert_eq!(plan.source.matches("__CHECKS__").count(), 1, "{language}");
        assert_eq!(plan.source.matches("__CODE__").count() , 2, "{language}");
    }
}

#[test]
fn ordinary_names_that_look_like_builtins_are_not_refused() {
    let code = "def valid(s):\n    open = []\n    for c in s:\n        open.append(c)\n    return len(open)\n";
    assert!(plan_code_verification(solution("Python", code, &["valid('ab') ==> 2"])).is_some());
}

#[test]
fn nothing_is_planned_without_a_runnable_language_or_checks() {
    assert!(plan_code_verification(solution("Java", "class A {}", &["new A() ==> 1"])).is_none());
    assert!(plan_code_verification(solution("Python", TWO_SUM_PY, &[])).is_none());
    assert!(plan_code_verification(solution("Python", TWO_SUM_PY, &["no separator here"])).is_none());
    assert!(plan_code_verification(solution("Python", "", &["f() ==> 1"])).is_none());
}

#[test]
fn an_already_verified_solution_is_not_planned_again() {
    let mut done = solution("Python", TWO_SUM_PY, &["Solution().twoSum([3,3], 6) ==> [0, 1]"]);
    done.verified_by = "Ran with Python 3".to_string();
    assert!(plan_code_verification(done).is_none());
}

#[test]
fn a_run_that_proves_nothing_leaves_the_models_checks_alone() {
    let before = solution("Python", TWO_SUM_PY, &["Solution().twoSum([3,3], 6) ==> [0, 1]"]);
    let crashed = VerificationRun { toolchain: "Python 3".into(), exit_code: -11, stdout: String::new(), stderr: "Segmentation fault".into(), timed_out: false };
    assert_eq!(finish_code_verification(before.clone(), crashed), before);
    let blocked = VerificationRun { toolchain: "Python 3".into(), exit_code: 0, stdout: "@@MFV {\"blocked\": \"os\"}\n".into(), stderr: String::new(), timed_out: false };
    assert_eq!(finish_code_verification(before.clone(), blocked), before);
    let bad_expectation = VerificationRun { toolchain: "Python 3".into(), exit_code: 0, stdout: "@@MFV {\"i\": 0, \"status\": \"badcheck\", \"detail\": \"NameError\"}\n".into(), stderr: String::new(), timed_out: false };
    assert_eq!(finish_code_verification(before.clone(), bad_expectation), before);
}

#[test]
fn only_a_leading_check_mark_counts_after_a_real_run() {
    let mut done = solution("Python", "x", &[]);
    done.verified_by = "Ran with Python 3".to_string();
    done.checks = vec!["≈ passwordCheck('a') → [1], same items".into(), "✓ f(1) → 1".into(), "✗ f(2) → got 3, expected 4".into()];
    assert_eq!(done.passing_check_count(), 1);
}

#[test]
fn the_prompt_asks_for_runnable_checks_only_where_they_can_run() {
    assert!(tests_prompt_block("Python").contains("Solution().twoSum"));
    assert!(tests_prompt_block("JavaScript").contains("new Solution()"));
    assert!(tests_prompt_block("Java").is_empty());
    let analysis = crate::code_analysis::CodeAnalysisResult {
        contains_code: true,
        screen_context: String::new(),
        problem_statement: "Two sum".into(),
        extracted_code: String::new(),
        language: "Python".into(),
        problem_type: crate::code_analysis::CodeProblemType::Algorithm,
        constraints: String::new(),
        examples: String::new(),
    };
    assert!(crate::code_analysis::build_code_solution_prompt(analysis.clone()).contains("TESTS:"));
    let mut java = analysis;
    java.language = "Java".into();
    assert!(!crate::code_analysis::build_code_solution_prompt(java).contains("TESTS:"));
}

#[test]
fn the_tests_section_is_parsed_from_a_solution_response() {
    let response = "APPROACH: hash map\nCODE:\n```python\ndef f(x): return x\n```\nTESTS:\n- f(1) ==> 1\n- f(2) ==> 2\nCHECKS:\n- Example 1 ✓\nEDGE_CASES:\n- none\nEXPLANATION: x";
    let parsed = parse_code_solution_response(response.to_string(), "Python".into());
    assert_eq!(parsed.tests, vec!["f(1) ==> 1", "f(2) ==> 2"]);
    assert_eq!(parsed.checks, vec!["Example 1 ✓"]);
}

fn verified(checks: &[&str]) -> CodeSolution {
    let mut done = solution("Python", "x", &[]);
    done.verified_by = "Ran with Python 3.12.4".to_string();
    done.checks = checks.iter().map(|c| c.to_string()).collect();
    done
}

#[test]
fn run_lines_are_split_into_call_got_and_expected() {
    let results = code_solution_example_results(verified(&[
        "✓ Solution().merge([[1,3]]) → [[1, 3]]",
        "✗ Solution().merge([[1,4],[4,5]]) → got [[1, 4], [4, 5]], expected [[1, 5]]",
        "≈ f([1,2]) → [2, 1], same items as expected [1, 2] in a different order",
        "✗ f(0) → ZeroDivisionError: integer division or modulo by zero",
        "✗ Timed out after 5s — the solution may be too slow",
    ]));
    assert_eq!(results.len(), 5);
    assert_eq!(results[0].outcome, ExampleOutcome::Passed);
    assert_eq!((results[0].call.as_str(), results[0].got.as_str()), ("Solution().merge([[1,3]])", "[[1, 3]]"));
    assert_eq!(results[1].outcome, ExampleOutcome::Failed);
    assert_eq!((results[1].got.as_str(), results[1].expected.as_str()), ("[[1, 4], [4, 5]]", "[[1, 5]]"));
    assert_eq!(results[2].outcome, ExampleOutcome::Reordered);
    assert_eq!((results[2].got.as_str(), results[2].expected.as_str()), ("[2, 1]", "[1, 2]"));
    assert_eq!(results[3].outcome, ExampleOutcome::Failed);
    assert!(results[3].detail.starts_with("ZeroDivisionError") && results[3].got.is_empty());
    assert_eq!(results[4].outcome, ExampleOutcome::Problem);
    assert!(results[4].detail.starts_with("Timed out"));
}

#[test]
fn a_got_value_containing_the_word_expected_still_splits_on_the_last_one() {
    let results = code_solution_example_results(verified(&["✗ f(1) → got 'expected, expected', expected 'x'"]));
    assert_eq!((results[0].got.as_str(), results[0].expected.as_str()), ("'expected, expected'", "'x'"));
}

#[test]
fn a_solution_that_was_not_run_has_no_results() {
    let mut traced = verified(&["✓ f(1) → 1"]);
    traced.verified_by = String::new();
    assert!(code_solution_example_results(traced).is_empty());
}
