import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { Activity, Cpu, Mic, Zap } from "lucide-react";
import { BarChart, type BarPoint } from "@/components/ui/bar-chart";
import {
  Card,
  DataTable,
  EmptyState,
  Meter,
  Panel,
  SectionHeader,
  StatTile,
  Td,
} from "@/components/ui/primitives";
import { formatRelative, getAccountSnapshot } from "@/lib/account";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = {
  title: "Usage",
  robots: { index: false, follow: false },
};

const WINDOW_DAYS = 30;

type UsageLog = {
  request_type: string;
  model_used: string | null;
  ai_model: string | null;
  credit_cost: number | null;
  duration_seconds: number | null;
  tokens_in: number | null;
  tokens_out: number | null;
  created_at: string | null;
};

const REQUEST_LABELS: Record<string, string> = {
  gemini_stream: "Streaming answer",
  gemini_generate: "Generated answer",
  openai_stt: "Speech to text",
  openrouter_stt: "Nova fallback STT",
  deepgram_flux: "Flux live STT",
  openrouter_stream: "DeepSeek live answer",
  openrouter_generate: "DeepSeek answer",
  openai_vision: "Screenshot understanding",
};

/** Local calendar days, oldest first — one bucket per day so gaps stay visible. */
function buildDayBuckets(days: number) {
  const buckets = new Map<string, { credits: number; minutes: number; requests: number }>();
  const today = new Date();
  today.setHours(0, 0, 0, 0);

  for (let i = days - 1; i >= 0; i -= 1) {
    const day = new Date(today);
    day.setDate(today.getDate() - i);
    buckets.set(day.toISOString().slice(0, 10), {
      credits: 0,
      minutes: 0,
      requests: 0,
    });
  }
  return buckets;
}

function shortLabel(iso: string): string {
  return new Date(`${iso}T00:00:00`).toLocaleDateString("en-US", {
    month: "short",
    day: "numeric",
  });
}

export default async function UsagePage() {
  const snapshot = await getAccountSnapshot();
  if (!snapshot) redirect("/sign-in?next=/dashboard/usage");

  const { user, plan, usage, currency, packCredits } = snapshot;
  const effectiveCreditLimit = currency === "BDT"
    ? (plan?.credit_limit_bdt ?? plan?.credit_limit ?? 0)
    : (plan?.credit_limit ?? 0);
  const since = new Date();
  since.setDate(since.getDate() - (WINDOW_DAYS - 1));
  since.setHours(0, 0, 0, 0);

  const supabase = await createClient();
  const { data } = await supabase
    .from("usage_logs")
    .select(
      "request_type,model_used,ai_model,credit_cost,duration_seconds,tokens_in,tokens_out,created_at",
    )
    .eq("user_id", user.id)
    .gte("created_at", since.toISOString())
    .order("created_at", { ascending: false });

  const logs = (data ?? []) as UsageLog[];

  // Aggregate once, three ways: by day, by request type, by model.
  const buckets = buildDayBuckets(WINDOW_DAYS);
  const byType = new Map<string, { count: number; credits: number }>();
  const byModel = new Map<string, { count: number; credits: number }>();

  for (const log of logs) {
    if (!log.created_at) continue;
    const key = new Date(log.created_at).toISOString().slice(0, 10);
    const bucket = buckets.get(key);
    if (bucket) {
      bucket.credits += log.credit_cost ?? 0;
      bucket.minutes += (log.duration_seconds ?? 0) / 60;
      bucket.requests += 1;
    }

    const typeKey = log.request_type;
    const typeEntry = byType.get(typeKey) ?? { count: 0, credits: 0 };
    typeEntry.count += 1;
    typeEntry.credits += log.credit_cost ?? 0;
    byType.set(typeKey, typeEntry);

    const modelKey = log.ai_model || log.model_used || "unknown";
    const modelEntry = byModel.get(modelKey) ?? { count: 0, credits: 0 };
    modelEntry.count += 1;
    modelEntry.credits += log.credit_cost ?? 0;
    byModel.set(modelKey, modelEntry);
  }

  const creditSeries: BarPoint[] = [...buckets].map(([iso, value]) => ({
    label: shortLabel(iso),
    value: Math.round(value.credits * 10) / 10,
  }));
  const minuteSeries: BarPoint[] = [...buckets].map(([iso, value]) => ({
    label: shortLabel(iso),
    value: Math.round(value.minutes * 10) / 10,
  }));

  const windowCredits = logs.reduce((sum, l) => sum + (l.credit_cost ?? 0), 0);
  const windowMinutes =
    logs.reduce((sum, l) => sum + (l.duration_seconds ?? 0), 0) / 60;
  const tokensOut = logs.reduce((sum, l) => sum + (l.tokens_out ?? 0), 0);

  const models = [...byModel.entries()].sort((a, b) => b[1].count - a[1].count);

  return (
    <div className="space-y-6">
      <SectionHeader
        eyebrow={`Last ${WINDOW_DAYS} days`}
        title="Usage"
        description="Every AI request and transcription minute charged to your account, straight from the usage log."
      />

      <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">
        <StatTile
          label="Credits spent"
          value={windowCredits.toFixed(1)}
          icon={Zap}
          hint={`across ${logs.length.toLocaleString()} requests`}
        />
        <StatTile
          label="Transcribed"
          value={windowMinutes.toFixed(1)}
          unit="min"
          icon={Mic}
        />
        <StatTile
          label="Requests"
          value={logs.length.toLocaleString()}
          icon={Activity}
        />
        <StatTile
          label="Tokens generated"
          value={tokensOut.toLocaleString()}
          icon={Cpu}
        />
      </div>

      {/* Two measures on different scales get two charts, never two y-axes. */}
      <div className="grid gap-5 lg:grid-cols-2">
        <Panel className="p-5">
          <BarChart
            title="Credits per day"
            data={creditSeries}
            unit="credits"
            decimals={1}
          />
        </Panel>
        <Panel className="p-5">
          <BarChart
            title="Transcription minutes per day"
            data={minuteSeries}
            unit="min"
            tone="info"
            decimals={1}
          />
        </Panel>
      </div>

      <div className="grid gap-5 lg:grid-cols-[minmax(0,1fr)_340px]">
        <Panel className="overflow-hidden p-0">
          <div className="border-b border-hairline-subtle px-6 py-5">
            <SectionHeader
              eyebrow="Breakdown"
              title="By model"
              description="Which model answered, and what it cost you."
            />
          </div>
          {models.length === 0 ? (
            <div className="p-5">
              <EmptyState
                icon={Activity}
                title="No requests in this window"
                description="Once you run a session in the desktop app, every request shows up here within seconds."
              />
            </div>
          ) : (
            <DataTable
              columns={[
                { key: "model", label: "Model" },
                { key: "requests", label: "Requests", align: "right" },
                { key: "credits", label: "Credits", align: "right" },
                { key: "share", label: "Share", align: "right" },
              ]}
            >
              {models.map(([model, stats]) => {
                const share =
                  windowCredits > 0
                    ? (stats.credits / windowCredits) * 100
                    : 0;
                return (
                  <tr key={model} className="transition-colors hover:bg-white/[0.02]">
                    <Td className="font-mono text-[12px] text-ink">{model}</Td>
                    <Td align="right" className="tabular">
                      {stats.count.toLocaleString()}
                    </Td>
                    <Td align="right" className="tabular">
                      {stats.credits.toFixed(1)}
                    </Td>
                    <Td align="right" className="tabular">
                      {share.toFixed(0)}%
                    </Td>
                  </tr>
                );
              })}
            </DataTable>
          )}
        </Panel>

        <aside className="space-y-5">
          <Card className="p-5">
            <p className="mf-eyebrow mb-5">Current period</p>
            <div className="space-y-5">
              <Meter
                label="Monthly cost-based credits"
                used={usage?.total_credits ?? 0}
                limit={effectiveCreditLimit}
                icon={Zap}
              />
              <div className="rounded-xl border border-hairline-subtle bg-white/[0.02] p-4">
                <p className="mf-eyebrow">Pack balance</p>
                <p className="tabular mt-2 text-xl font-bold text-ink">{packCredits.toFixed(1)} credits</p>
                <p className="mt-1 text-xs text-ink-tertiary">Used after the monthly allowance</p>
              </div>
            </div>
          </Card>

          <Card className="p-5">
            <p className="mf-eyebrow mb-4">By request type</p>
            <ul className="space-y-3">
              {[...byType.entries()]
                .sort((a, b) => b[1].count - a[1].count)
                .map(([type, stats]) => (
                  <li key={type} className="flex items-center justify-between gap-3">
                    <span className="text-[13px] text-ink-secondary">
                      {REQUEST_LABELS[type] ?? type}
                    </span>
                    <span className="tabular text-[13px] text-ink">
                      {stats.count.toLocaleString()}
                      <span className="text-ink-faint">
                        {" · "}
                        {stats.credits.toFixed(1)} cr
                      </span>
                    </span>
                  </li>
                ))}
              {byType.size === 0 ? (
                <li className="text-[13px] text-ink-faint">
                  Nothing recorded in this window.
                </li>
              ) : null}
            </ul>
          </Card>

          {logs.length > 0 ? (
            <Card className="p-5">
              <p className="mf-eyebrow mb-4">Most recent</p>
              <ul className="space-y-2.5">
                {logs.slice(0, 6).map((log, i) => (
                  <li
                    key={`${log.created_at}-${i}`}
                    className="flex items-center justify-between gap-3 text-[13px]"
                  >
                    <span className="truncate text-ink-secondary">
                      {REQUEST_LABELS[log.request_type] ?? log.request_type}
                    </span>
                    <span className="shrink-0 text-xs text-ink-faint">
                      {formatRelative(log.created_at)}
                    </span>
                  </li>
                ))}
              </ul>
            </Card>
          ) : null}
        </aside>
      </div>
    </div>
  );
}
