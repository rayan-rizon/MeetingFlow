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
  return {
    total: results.length,
    passed: results.filter((r) => r.passed).length,
    errors: results.filter((r) => r.error).length,
    medianLatencyMs: median(latencies),
    p90LatencyMs: latencies.length
      ? [...latencies].sort((a, b) => a - b)[Math.min(latencies.length - 1, Math.ceil(latencies.length * 0.9) - 1)]
      : 0,
    tokensIn: results.reduce((sum, r) => sum + (r.tokensIn ?? 0), 0),
    tokensOut: results.reduce((sum, r) => sum + (r.tokensOut ?? 0), 0),
    costUSD: Number(results.reduce((sum, r) => sum + (r.costUSD ?? 0), 0).toFixed(6)),
    judgeCostUSD: Number(results.reduce((sum, r) => sum + (r.judgeCostUSD ?? 0), 0).toFixed(6)),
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
  lines.push("");
  lines.push(
    `**${summary.passed}/${summary.total} scenarios passed** (${pct(summary.passed, summary.total)})` +
      (summary.errors ? ` · ${summary.errors} errored` : "") +
      ` · median ${summary.medianLatencyMs}ms · p90 ${summary.p90LatencyMs}ms` +
      ` · ${summary.tokensIn}/${summary.tokensOut} tokens in/out` +
      (summary.costUSD ? ` · $${summary.costUSD.toFixed(4)} billed ($${(summary.costUSD / Math.max(1, summary.total)).toFixed(6)}/answer)` : "") +
      (summary.judgeCostUSD ? ` · judge $${summary.judgeCostUSD.toFixed(4)}` : ""),
  );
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
    lines.push(`**Why it failed:** ${result.failureSummary.join(" · ")}`);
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
      `| ${r.id} | ${r.criterion} | ${r.passed ? "pass" : "**FAIL**"} | ${r.wordCount ?? "—"} | ${
        r.latencyMs ?? "—"
      }ms | ${notes.replace(/\|/g, "\\|").slice(0, 180)} |`,
    );
  }
  lines.push("");

  return lines.join("\n");
}
