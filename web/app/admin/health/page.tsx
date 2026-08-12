import { Activity, CircleDollarSign, Gauge, HeartPulse, TriangleAlert, Zap } from "lucide-react";
import { Card, DataTable, Panel, SectionHeader, StatTile, StatusPill, Td } from "@/components/ui/primitives";
import { compact, getAIUsageBreakdown, getSystemHealth, requireAdmin } from "@/lib/admin";

export const dynamic = "force-dynamic";

function componentLabel(value: string): string {
  return ({
    database: "Database & auth",
    "ai-proxy": "AI answers",
    "nova-stt": "Nova fallback STT",
    "flux-relay": "Flux live STT",
    vision: "Screenshot vision",
    "stripe-webhook": "Billing webhook",
  } as Record<string, string>)[value] ?? value;
}

export default async function AdminHealthPage() {
  await requireAdmin();
  const [health, usage] = await Promise.all([getSystemHealth(), getAIUsageBreakdown(30)]);
  const totalCost = usage.reduce((sum, row) => sum + Number(row.estimated_cost_usd), 0);
  const credits = usage.reduce((sum, row) => sum + Number(row.credits), 0);
  const requests = usage.reduce((sum, row) => sum + Number(row.requests), 0);
  const audioMinutes = usage.reduce((sum, row) => sum + Number(row.audio_minutes), 0);
  const degraded = health.filter((row) => row.status !== "ok").length;

  return (
    <div className="space-y-6">
      <SectionHeader
        eyebrow="Operations"
        title="Health & AI cost"
        description="Passive production telemetry: availability, p95 latency, model consumption, and estimated provider COGS."
      />

      {degraded > 0 ? (
        <div className="flex items-start gap-3 rounded-xl border border-warn/25 bg-warn-dim p-4 text-[13px] text-warn">
          <TriangleAlert className="mt-0.5 size-4 shrink-0" />
          {degraded} component{degraded === 1 ? "" : "s"} need attention or have no recent traffic.
        </div>
      ) : null}

      <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">
        <StatTile label="Provider COGS" value={`$${totalCost.toFixed(4)}`} icon={CircleDollarSign} hint="Estimated from measured tokens/audio" />
        <StatTile label="Credits billed" value={compact(Math.round(credits))} icon={Zap} hint="One credit = $0.001 buffered cost" />
        <StatTile label="AI requests" value={compact(requests)} icon={Activity} hint="Last 30 days" />
        <StatTile label="Audio processed" value={audioMinutes.toFixed(1)} unit="min" icon={Gauge} hint="Nova + Flux lanes" />
      </div>

      <div className="grid gap-4 md:grid-cols-2 xl:grid-cols-3">
        {health.map((row) => (
          <Card key={row.component} className="p-5">
            <div className="flex items-start justify-between gap-3">
              <div className="flex items-center gap-2.5">
                <HeartPulse className={row.status === "ok" ? "size-4 text-ok" : "size-4 text-warn"} />
                <div>
                  <p className="text-[13px] font-semibold text-ink">{componentLabel(row.component)}</p>
                  <p className="text-xs text-ink-faint">{row.provider}</p>
                </div>
              </div>
              <StatusPill tone={row.status === "ok" ? "ok" : "warn"}>{row.status}</StatusPill>
            </div>
            <dl className="mt-5 grid grid-cols-2 gap-4 border-t border-hairline-subtle pt-4 text-[12px]">
              <div><dt className="text-ink-faint">24h success</dt><dd className="tabular mt-1 text-ink">{Number(row.success_rate).toFixed(1)}%</dd></div>
              <div><dt className="text-ink-faint">p95 latency</dt><dd className="tabular mt-1 text-ink">{row.p95_latency_ms === null ? "—" : `${row.p95_latency_ms} ms`}</dd></div>
            </dl>
            <p className="mt-3 text-[11px] text-ink-faint">
              {row.last_checked_at
                ? `Last signal ${new Date(row.last_checked_at).toLocaleString("en-US", { dateStyle: "medium", timeStyle: "short" })}`
                : "No telemetry received in the last 24 hours"}
            </p>
            {row.last_error_code ? <p className="mt-3 font-mono text-[10px] text-danger">Last: {row.last_error_code}</p> : null}
          </Card>
        ))}
      </div>

      <Panel className="overflow-hidden p-0">
        <div className="border-b border-hairline-subtle px-6 py-5">
          <SectionHeader eyebrow="Last 30 days" title="Usage and estimated COGS by model" description="Provider list prices; excludes tax, exchange movement, and fixed infrastructure." />
        </div>
        <DataTable columns={[
          { key: "provider", label: "Provider" },
          { key: "model", label: "Model" },
          { key: "requests", label: "Requests", align: "right" },
          { key: "tokens", label: "Tokens", align: "right" },
          { key: "audio", label: "Audio min", align: "right" },
          { key: "credits", label: "Credits", align: "right" },
          { key: "cost", label: "Est. COGS", align: "right" },
        ]}>
          {usage.map((row) => (
            <tr key={`${row.provider}-${row.model}`} className="transition-colors hover:bg-white/[0.02]">
              <Td>{row.provider}</Td>
              <Td className="font-mono text-[11px] text-ink">{row.model}</Td>
              <Td align="right" className="tabular">{Number(row.requests).toLocaleString()}</Td>
              <Td align="right" className="tabular">{compact(Number(row.tokens_in) + Number(row.tokens_out))}</Td>
              <Td align="right" className="tabular">{Number(row.audio_minutes).toFixed(1)}</Td>
              <Td align="right" className="tabular">{Number(row.credits).toFixed(1)}</Td>
              <Td align="right" className="tabular text-ink">${Number(row.estimated_cost_usd).toFixed(4)}</Td>
            </tr>
          ))}
        </DataTable>
      </Panel>
    </div>
  );
}
