#!/usr/bin/env bash
# Low-cost comparison of the selectable answer models against GPT-6 Luna.
#
# One pass (no --repeat), rule-based graders only (no LLM judge), and the
# personal-facts suite left out: 62 scenarios per model, about $1 in total at
# OpenRouter list prices, most of it Claude Sonnet.
#
#   OPENROUTER_API_KEY=... bash scripts/qa-eval/compare-answer-models.sh
#
# Reports land in scripts/qa-eval/reports/ (one .md + .json per model).
set -uo pipefail

if [ -z "${OPENROUTER_API_KEY:-}" ]; then
  echo "Set OPENROUTER_API_KEY in the environment first." >&2
  exit 1
fi

cd "$(dirname "$0")/../.."
SUITES="direct-relevance,topic-tracking,contextual-memory,speaker-attribution,edge-handling,release-critical,profile-context,coding-interview"

for model in gpt-6-luna claude-haiku-5.5 deepseek-v4.1-flash glm-5.3-flash claude-sonnet-5.5; do
  echo "=== $model"
  # A failing scenario exits non-zero; keep going so every model is measured.
  node scripts/qa-eval/run.mjs --model "$model" --suites "$SUITES" --concurrency 4 | tail -4
done
