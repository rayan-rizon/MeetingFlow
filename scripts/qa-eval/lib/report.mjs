// Report rendering. One JSON file for diffing runs, one Markdown file to read.

const CRITERION_TITLES = {
  direct_relevance: "Direct Relevance & Factuality",
  topic_tracking: "Context & Topic Tracking",
  contextual_memory: "Contextual Memory",
  speaker_attribution: "Speaker Attribution",
  edge_handling: "Edge & Interruption Handling",
};

function pct(n, d) {
  return d === 0 ? "—" : `${Math.round((n / d) * 100)}%`;
}

function median(values) {
  if (!values.length) return 0;
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.floor(sorted.length / 2)];
}

export function summarize(results) {
  const byCriterion = new Map();
  for (const result of results) {
    const key = result.criterion || "uncategorised";
    if (!byCriterion.has(key)) byCriterion.set(key, []);
    byCriterion.get(key).push(result);
  }

  const criteria = [...byCriterion.entries()].map(([key, group]) => {
    const passed = group.filter((r) => r.passed).length;
    const judged = group.map((r) => r.judge?.mean).filter((m) => typeof m === "number");
    return {
      criterion: key,
      title: CRITERION_TITLES[key] ?? key,
      total: group.length,
      passed,
      failed: group.length - passed,
      passRate: group.length ? passed / group.length : 0,
      judgeMean: judged.length
        ? Number((judged.reduce((a, b) => a + b, 0) / judged.length).toFixed(2))
        : null,
    };
  });

  const latencies = results.map((r) => r.latencyMs).filter((n) => typeof n === "number" && n > 0);
  const trials = new Map();
  for (const r of results) {
    const id = r.scenarioId ?? r.id;
    trials.set(id, [...(trials.get(id) ?? []), r]);
  }
  return {
    total: results.length,
    passed: results.filter((r) => r.passed).length,
    errors: results.filter((r) => r.error).length,
    unverified: results.filter((r) => r.status === "unverified").length,
    mechanicalPassed: results.filter((r) => r.mechanicalPassed).length,
    missingCost: results.filter((r) => r.costUSD == null && !r.replayed).length,
    missingJudgeCost: results.filter((r) => r.judge && r.judgeCostUSD == null).length,
    repeatedScenarios: [...trials.values()].filter((rs) => rs.length > 1).length,
    allTrialsPassed: [...trials.values()].filter((rs) => rs.length > 1 && rs.every((r) => r.passed)).length,
    medianLatencyMs: median(latencies),
    p90LatencyMs: latencies.length
      ? [...latencies].sort((a, b) => a - b)[Math.min(latencies.length - 1, Math.ceil(latencies.length * 0.9) - 1)]
      : 0,
    tokensIn: results.reduce((sum, r) => sum + (r.tokensIn ?? 0), 0),
    tokensOut: results.reduce((sum, r) => sum + (r.tokensOut ?? 0), 0),
    costUSD: Number(results.reduce((sum, r) => sum + (r.costUSD ?? 0), 0).toFixed(6)),
    judgeCostUSD: Number(results.reduce((sum, r) => sum + (r.judgeCostUSD ?? 0), 0).toFixed(6)),
    judgeTokensIn: results.reduce((sum, r) => sum + (r.judge?.tokensIn ?? 0), 0),
    judgeTokensOut: results.reduce((sum, r) => sum + (r.judge?.tokensOut ?? 0), 0),
    criteria,
  };
}

export function renderMarkdown({ meta, summary, results }) {
  const lines = [];
  lines.push(`# QA report — ${meta.modelLabel}`);
  lines.push("");
  lines.push(
    `Run ${meta.runId} · provider \`${meta.provider}\` · model \`${meta.model}\` · ${meta.startedAt}`,
  );
  if (meta.judgeLabel) lines.push(`Judge: \`${meta.judgeLabel}\``);
  if (meta.mode) lines.push(`Mode: **${meta.mode}** · tier: ${meta.tier}`);
  lines.push("These are evaluation results on covered scenarios, not a real-world accuracy estimate.");
  if (meta.mode?.includes("replay")) lines.push("Saved outputs re-graded without model calls; this does not verify current model quality or latency.");
  lines.push("");
  lines.push(
    `**${summary.passed}/${summary.total} scenarios passed** (${pct(summary.passed, summary.total)})` +
      (summary.errors ? ` · ${summary.errors} errored` : "") +
      (summary.unverified ? ` · **${summary.unverified} semantically unverified**` : "") +
      ` · median ${summary.medianLatencyMs}ms · p90 ${summary.p90LatencyMs}ms` +
      ` · ${summary.tokensIn}/${summary.tokensOut} tokens in/out` +
      (summary.costUSD ? ` · $${summary.costUSD.toFixed(4)} billed ($${(summary.costUSD / Math.max(1, summary.total)).toFixed(6)}/answer)` : "") +
      (summary.judgeCostUSD ? ` · judge $${summary.judgeCostUSD.toFixed(4)}` : ""),
  );
  lines.push(`Mechanical checks: ${summary.mechanicalPassed ?? "—"}/${summary.total}. Repeated scenarios passing every trial: ${summary.allTrialsPassed ?? 0}/${summary.repeatedScenarios ?? 0}.`);
  if (summary.missingCost) lines.push(`Billed cost is incomplete: ${summary.missingCost} answer(s) have no provider cost metadata.`);
  if (summary.missingJudgeCost) lines.push(`Judge billing is incomplete: ${summary.missingJudgeCost} evaluation(s) have no cost metadata.`);
  if (meta.budget) lines.push(`Budget: ${meta.budget.requests}/${meta.budget.maxRequests} calls; ${meta.budget.reservedTokens}/${meta.budget.maxTokens} reserved token units (conservative input/output envelope, not measured billing).`);
  if (meta.judgeLabel) lines.push(`Judge tokens: ${summary.judgeTokensIn}/${summary.judgeTokensOut} in/out (additional to answer tokens).`);
  lines.push("");

  lines.push("| Criterion | Pass | Rate | Judge mean |");
  lines.push("| --- | --- | --- | --- |");
  for (const c of summary.criteria) {
    lines.push(
      `| ${c.title} | ${c.passed}/${c.total} | ${pct(c.passed, c.total)} | ${c.judgeMean ?? "—"} |`,
    );
  }
  lines.push("");

  const failures = results.filter((r) => !r.passed);
  lines.push(`## Failures (${failures.length})`);
  lines.push("");
  if (!failures.length) lines.push("_None._");
  for (const result of failures) {
    lines.push(`### ${result.id} — ${result.title || result.criterion}`);
    lines.push("");
    if (result.error) {
      lines.push(`**Error:** ${result.error}`);
      lines.push("");
      continue;
    }
    lines.push(`**Said to the user:** ${result.spokenText}`);
    lines.push("");
    lines.push(`**Assistant replied:**`);
    lines.push("");
    lines.push("> " + (result.answer || "(empty)").split("\n").join("\n> "));
    lines.push("");
    lines.push(`**Status:** ${result.status ?? "fail"}. ${result.failureSummary.join(" · ") || "Semantic quality has not been verified."}`);
    if (result.judge?.why) lines.push(`**Judge:** ${result.judge.why}`);
    lines.push("");
  }

  lines.push("## All scenarios");
  lines.push("");
  lines.push("| ID | Criterion | Result | Words | Latency | Notes |");
  lines.push("| --- | --- | --- | --- | --- | --- |");
  for (const r of results) {
    const notes = r.error
      ? r.error
      : [...r.failureSummary, ...(r.softNotes ?? [])].join("; ") || "—";
    lines.push(
      `| ${r.id} | ${r.criterion} | ${r.passed ? "pass" : `**${(r.status ?? "fail").toUpperCase()}**`} | ${r.wordCount ?? "—"} | ${
        r.latencyMs ?? "—"
      }ms | ${notes.replace(/\|/g, "\\|").slice(0, 180)} |`,
    );
  }
  lines.push("");

  return lines.join("\n");
}
