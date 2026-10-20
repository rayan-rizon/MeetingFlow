import type { Metadata } from "next";
import Link from "next/link";
import { Download, Monitor } from "lucide-react";
import {
  Blank,
  Cell,
  Chip,
  Deck,
  DeckHeader,
  Grid,
  NUM,
  PageHead,
  Rail,
  RailCell,
  Row,
  WindowPicker,
  ago,
  num,
} from "@/components/console/kit";
import { Spark } from "@/components/console/charts";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import { getSoftwareAdoption, withAdmin } from "@/lib/admin";
import { softwarePlatformName, softwareVersionName } from "@/lib/software-adoption";
import { cn } from "@/lib/utils";

export const metadata: Metadata = { title: "Software" };
export const dynamic = "force-dynamic";

const DECK_LINK =
  "text-[11.5px] font-medium text-ink-tertiary transition-colors hover:text-ink";

export default async function AdminSoftwarePage({
  searchParams,
}: {
  searchParams: Promise<{ days?: string }>;
}) {
  const params = await searchParams;
  const days = [7, 30, 90].includes(Number(params.days)) ? Number(params.days) : 30;
  const [, data] = await withAdmin(() => getSoftwareAdoption(days));

  // Limit initial account rows to 20 for scrolling responsiveness, matching overview limits
  const visibleAccounts = data ? data.accounts.slice(0, 20) : [];

  return (
    <div className="space-y-4">
      <PageHead
        title="Software"
        description="Desktop client downloads, active app installations, and version distribution."
      >
        <div className="flex items-center gap-3">
          {data ? (
            <span className="hidden items-center gap-1.5 text-[11.5px] text-ink-tertiary sm:inline-flex">
              <span className="size-1.5 rounded-full bg-emerald-400" />
              Updated {ago(data.generated_at)}
            </span>
          ) : null}
          <WindowPicker days={days} basePath="/admin/software" />
        </div>
      </PageHead>

      {!data ? (
        <Deck className="overflow-hidden">
          <Blank icon={Monitor} title="Software telemetry pending">
            Telemetry will appear here once migrations are applied and desktop clients report version check-ins.
          </Blank>
        </Deck>
      ) : (
        <>
          {/* ── Top-level KPIs ────────────────────────────────────────────── */}
          <Rail className="lg:grid-cols-4">
            <RailCell
              label="Download requests"
              value={num(data.totals.download_requests)}
              sub={`${days}d window · deduplicated`}
              spark={<Spark data={data.daily.map((d) => d.downloads)} />}
              tip="Installer handoffs with analytics enabled. Excludes direct links and automatic updates."
            />
            <RailCell
              label="Desktop users"
              value={num(data.totals.app_users)}
              sub={`${num(data.totals.devices)} total devices`}
              tip="Distinct signed-in accounts that checked in from an updated desktop app."
            />
            <RailCell
              label="Active users"
              value={num(data.totals.active_window)}
              sub={`${num(data.totals.active_24h)} in 24h · ${num(data.totals.active_7d)} in 7d`}
              spark={<Spark data={data.daily.map((d) => d.users)} />}
              tip="Distinct accounts whose desktop app checked in during the selected reporting period."
            />
            <RailCell
              label="Meeting users"
              value={num(data.totals.meeting_users)}
              sub={`Completed session in ${days}d`}
              tip="Accounts with at least one completed meeting session in this reporting period."
            />
          </Rail>

          {/* ── Platform split ────────────────────────────────────────────── */}
          <div className="grid gap-4 md:grid-cols-2">
            {data.platforms.map((platform) => {
              const totalActive = data.totals.active_window || 1;
              const activeShare = Math.round((platform.active_users / totalActive) * 100);

              return (
                <Deck key={platform.platform} className="flex flex-col justify-between overflow-hidden">
                  <div>
                    <DeckHeader
                      title={softwarePlatformName(platform.platform)}
                      label={`${days}d window`}
                    >
                      <div className="flex items-center gap-2">
                        <span className="flex size-6 items-center justify-center rounded-md border border-white/10 bg-white/[0.04] text-ink">
                          {platform.platform === "mac" ? (
                            <AppleIcon size={13} />
                          ) : (
                            <WindowsIcon size={12} />
                          )}
                        </span>
                        <Chip tone="idle">{activeShare}% active</Chip>
                      </div>
                    </DeckHeader>

                    <div className="grid grid-cols-3 divide-x divide-hairline-subtle bg-white/[0.015]">
                      <div className="px-4 py-3.5">
                        <p className="text-[11.5px] font-medium text-ink-tertiary">Downloads</p>
                        <p className={cn(NUM, "mt-1 text-[19px] font-bold text-ink")}>
                          {num(platform.download_requests)}
                        </p>
                        <p className="mt-0.5 text-[10.5px] text-ink-faint">requests</p>
                      </div>
                      <div className="px-4 py-3.5">
                        <p className="text-[11.5px] font-medium text-ink-tertiary">Active accounts</p>
                        <p className={cn(NUM, "mt-1 text-[19px] font-bold text-ink")}>
                          {num(platform.active_users)}
                        </p>
                        <p className="mt-0.5 text-[10.5px] text-ink-faint">in {days}d</p>
                      </div>
                      <div className="px-4 py-3.5">
                        <p className="text-[11.5px] font-medium text-ink-tertiary">Devices</p>
                        <p className={cn(NUM, "mt-1 text-[19px] font-bold text-ink")}>
                          {num(platform.devices)}
                        </p>
                        <p className="mt-0.5 text-[10.5px] text-ink-faint">all time</p>
                      </div>
                    </div>
                  </div>

                  {/* Subtle active proportion bar */}
                  <div className="border-t border-hairline-subtle px-4 py-2.5">
                    <div className="flex items-center justify-between text-[11px]">
                      <span className="text-ink-tertiary">Share of active users</span>
                      <span className={cn(NUM, "font-semibold text-ink")}>{activeShare}%</span>
                    </div>
                    <div className="mt-1.5 h-1 w-full overflow-hidden rounded-full bg-white/[0.06]">
                      <div
                        className="h-full rounded-full bg-brand-400 transition-[width] duration-300 ease-out"
                        style={{ width: `${Math.max(activeShare, 2)}%` }}
                      />
                    </div>
                  </div>
                </Deck>
              );
            })}
          </div>

          {/* ── Paired Distribution Grid: 7 cols versions, 5 cols downloads ── */}
          <div className="grid grid-cols-12 gap-4">
            {/* ── Versions in use (col-span-7) ── */}
            <Deck className="col-span-12 overflow-hidden lg:col-span-7">
              <DeckHeader
                title="Versions in use"
                label={`${data.versions.length} ${data.versions.length === 1 ? "build" : "builds"}`}
                note={`Observed in the last ${days} days`}
              />
              {!data.versions.length ? (
                <Blank icon={Monitor} title="No app check-ins yet">
                  Users will appear here after signing in with an updated desktop client.
                </Blank>
              ) : (
                <Grid
                  minWidth={480}
                  columns={[
                    { key: "platform", label: "Platform" },
                    { key: "version", label: "Version" },
                    { key: "channel", label: "Channel" },
                    { key: "users", label: "Accounts", align: "right" },
                    { key: "devices", label: "Devices", align: "right" },
                    { key: "seen", label: "Last seen", align: "right" },
                  ]}
                >
                  {data.versions.map((v) => (
                    <Row
                      key={`${v.platform}-${v.architecture}-${v.version}-${v.build}-${v.channel}`}
                    >
                      <Cell>
                        <div className="flex items-center gap-1.5">
                          <span className="flex size-5 shrink-0 items-center justify-center rounded border border-white/10 bg-white/[0.04] text-ink">
                            {v.platform === "mac" ? (
                              <AppleIcon size={12} />
                            ) : (
                              <WindowsIcon size={11} />
                            )}
                          </span>
                          <span className="font-medium text-ink">
                            {softwarePlatformName(v.platform)}
                          </span>
                          <span className="rounded bg-white/[0.05] px-1 py-0.5 text-[10px] font-mono text-ink-tertiary">
                            {v.architecture}
                          </span>
                        </div>
                      </Cell>
                      <Cell className={cn(NUM, "font-semibold text-ink")}>
                        {softwareVersionName(v.version)}
                      </Cell>
                      <Cell>
                        <Chip
                          tone={
                            v.channel === "stable"
                              ? "ok"
                              : v.channel === "beta"
                                ? "brand"
                                : "idle"
                          }
                        >
                          {v.channel}
                        </Chip>
                      </Cell>
                      <Cell align="right" className={cn(NUM, "font-semibold text-ink")}>
                        {num(v.users)}
                      </Cell>
                      <Cell align="right" className={cn(NUM, "text-ink-secondary")}>
                        {num(v.devices)}
                      </Cell>
                      <Cell align="right" className="text-[11.5px] text-ink-tertiary">
                        {ago(v.last_seen)}
                      </Cell>
                    </Row>
                  ))}
                </Grid>
              )}
            </Deck>

            {/* ── Requested downloads (col-span-5) ── */}
            <Deck className="col-span-12 overflow-hidden lg:col-span-5">
              <DeckHeader
                title="Requested downloads"
                label={`${num(data.totals.download_requests)} requests`}
                note="Installer requests from website"
              />
              {!data.download_versions.length ? (
                <Blank icon={Download} title="No tracked download requests yet">
                  Website installer requests will appear here, grouped by platform and version.
                </Blank>
              ) : (
                <Grid
                  minWidth={360}
                  columns={[
                    { key: "platform", label: "Platform" },
                    { key: "version", label: "Version" },
                    { key: "channel", label: "Channel" },
                    { key: "requests", label: "Requests", align: "right" },
                  ]}
                >
                  {data.download_versions.map((v) => (
                    <Row key={`${v.platform}-${v.architecture}-${v.version}-${v.channel}`}>
                      <Cell>
                        <div className="flex items-center gap-1.5">
                          <span className="flex size-5 shrink-0 items-center justify-center rounded border border-white/10 bg-white/[0.04] text-ink">
                            {v.platform === "mac" ? (
                              <AppleIcon size={12} />
                            ) : (
                              <WindowsIcon size={11} />
                            )}
                          </span>
                          <span className="font-medium text-ink">
                            {softwarePlatformName(v.platform)}
                          </span>
                          <span className="rounded bg-white/[0.05] px-1 py-0.5 text-[10px] font-mono text-ink-tertiary">
                            {v.architecture}
                          </span>
                        </div>
                      </Cell>
                      <Cell className={cn(NUM, "font-semibold text-ink")}>
                        {softwareVersionName(v.version)}
                      </Cell>
                      <Cell>
                        <Chip
                          tone={
                            v.channel === "stable"
                              ? "ok"
                              : v.channel === "beta"
                                ? "brand"
                                : "idle"
                          }
                        >
                          {v.channel}
                        </Chip>
                      </Cell>
                      <Cell align="right" className={cn(NUM, "font-semibold text-ink")}>
                        {num(v.requests)}
                      </Cell>
                    </Row>
                  ))}
                </Grid>
              )}
            </Deck>
          </div>

          {/* ── Connected App Accounts ─────────────────────────────────────── */}
          <Deck className="overflow-hidden">
            <DeckHeader
              title="App accounts"
              label={`${data.accounts.length} recent`}
              note="Accounts actively connected to desktop software"
            >
              <Link href="/admin/users" className={DECK_LINK}>
                User directory ›
              </Link>
            </DeckHeader>
            {!data.accounts.length ? (
              <Blank icon={Monitor} title="No reporting accounts yet">
                Accounts will appear once signed into the desktop client.
              </Blank>
            ) : (
              <>
                <Grid
                  minWidth={460}
                  columns={[
                    { key: "account", label: "Account" },
                    { key: "devices", label: "Devices", align: "right" },
                    { key: "first", label: "First seen", align: "right" },
                    { key: "seen", label: "Last seen", align: "right" },
                  ]}
                >
                  {visibleAccounts.map((a) => (
                    <Row key={a.user_id}>
                      <Cell>
                        <Link
                          href={`/admin/users/${a.user_id}`}
                          className="group inline-flex flex-col origin-left transition-[color,transform] duration-150 ease-out hover:text-brand-300 active:scale-[0.98]"
                        >
                          <span className="font-semibold text-ink group-hover:text-brand-300">
                            {a.full_name || a.email}
                          </span>
                          {a.full_name ? (
                            <span className="text-[11px] font-normal text-ink-tertiary">
                              {a.email}
                            </span>
                          ) : null}
                        </Link>
                      </Cell>
                      <Cell align="right" className={cn(NUM, "font-semibold text-ink")}>
                        {num(a.devices)}
                      </Cell>
                      <Cell align="right" className="text-[11.5px] text-ink-tertiary">
                        {ago(a.first_seen)}
                      </Cell>
                      <Cell align="right" className="text-[11.5px] text-ink-tertiary">
                        {ago(a.last_seen)}
                      </Cell>
                    </Row>
                  ))}
                </Grid>
                {data.accounts.length > 20 ? (
                  <div className="flex items-center justify-between border-t border-hairline-subtle px-4 py-2.5 text-[11.5px] text-ink-tertiary">
                    <span>
                      Showing 20 of {data.accounts.length} recent desktop accounts
                    </span>
                    <Link href="/admin/users" className={DECK_LINK}>
                      View all in user directory ›
                    </Link>
                  </div>
                ) : null}
              </>
            )}
          </Deck>
        </>
      )}
    </div>
  );
}
