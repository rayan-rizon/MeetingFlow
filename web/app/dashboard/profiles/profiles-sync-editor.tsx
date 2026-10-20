"use client";

import { useEffect, useRef, useState, type ReactNode } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import Image from "next/image";
import { ProfileSelect } from "./profile-select";
import {
  AlertCircle,
  ArrowLeft,
  Bot,
  Briefcase,
  CheckCircle2,
  Cloud,
  Copy,
  FileText,
  Globe,
  Languages,
  MoreHorizontal,
  Pencil,
  Plus,
  RefreshCw,
  SlidersHorizontal,
  Sparkles,
  Trash2,
  Zap,
} from "lucide-react";
import {
  Button,
  Chip,
  Deck,
  DECK,
  DeckHeader,
  FIELD,
  NUM,
} from "@/components/console/kit";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import { cn } from "@/lib/utils";
import { languageOptions } from "@/lib/types";
import { basicSyncRpc } from "@/lib/basic-sync-client";
import {
  LENGTHS,
  MEETING_TYPES,
  syncConflictFields,
  SYNC_SETTING_DEFAULTS,
  TONES,
  type SyncPayload,
  type SyncRecord,
} from "@/lib/basic-sync";

const inputClass = cn(
  FIELD,
  "h-9.5 rounded-xl text-sm bg-white/[0.03] border-hairline focus:border-brand-400/60 focus:bg-white/[0.05] transition-[border-color,background-color] duration-150 ease-out",
);

const textFields = [
  {
    key: "profileName",
    label: "Profile name",
    placeholder: "e.g. Senior Frontend at Stripe",
    required: true,
  },
  {
    key: "role",
    label: "Target role",
    placeholder: "e.g. Staff Software Engineer",
    required: false,
  },
  {
    key: "companyName",
    label: "Company",
    placeholder: "e.g. Stripe, OpenAI",
    required: false,
  },
  {
    key: "industry",
    label: "Industry",
    placeholder: "e.g. FinTech, Developer Tools",
    required: false,
  },
  {
    key: "experienceLevel",
    label: "Experience level",
    placeholder: "e.g. Mid-Level, Senior, Staff",
    required: false,
  },
] as const;

function formatSyncTime(date: Date): string {
  return date.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });
}

export function ProfilesSyncEditor({
  userId,
  initialRows,
  initialError,
  mode = "profiles",
  profileKey,
  initialDraft,
  heading,
}: {
  userId: string;
  initialRows: SyncRecord[];
  initialError: string | null;
  mode?: "profiles" | "editor";
  profileKey?: string;
  initialDraft?: SyncPayload;
  heading?: ReactNode;
}) {
  const router = useRouter();
  const [rows, setRows] = useState(initialRows);
  const initialProfile = initialRows.find(
    (row) =>
      row.record_key === profileKey && !row.deleted && profileKey !== undefined,
  );
  const [selected, setSelected] = useState<string | null>(
    profileKey ??
      (initialDraft ? `profile:${initialDraft.id}` : null) ??
      initialRows.find((r) => !r.deleted && r.record_key.startsWith("profile:"))
        ?.record_key ??
      null,
  );
  const [draft, setDraft] = useState<SyncPayload | null>(
    initialDraft ?? initialProfile?.payload ?? null,
  );
  const [dirty, setDirty] = useState(Boolean(initialDraft));
  const [busy, setBusy] = useState(false);
  const [activeTab, setActiveTab] = useState<string>("resume");
  const [syncState, setSyncState] = useState<
    "idle" | "syncing" | "synced" | "error"
  >("idle");
  const [syncFeedback, setSyncFeedback] = useState<{
    text: string;
    type: "warn" | "error";
  } | null>(initialError ? { text: initialError, type: "error" } : null);
  const [lastSyncedAt, setLastSyncedAt] = useState<Date | null>(null);
  const syncedTimerRef = useRef<NodeJS.Timeout | null>(null);

  function triggerFeedback(text: string, type: "warn" | "error") {
    setSyncFeedback({ text, type });
  }

  useEffect(() => {
    return () => {
      if (syncedTimerRef.current) clearTimeout(syncedTimerRef.current);
    };
  }, []);

  const [loadFailed, setLoadFailed] = useState(Boolean(initialError));
  const [conflict, setConflict] = useState<{
    key: string;
    payload: SyncPayload;
    deleted: boolean;
    remote: SyncRecord | null;
  } | null>(null);
  const conflictRef = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (conflict) conflictRef.current?.focus();
  }, [conflict]);

  const [pendingDelete, setPendingDelete] = useState(false);
  const [pendingDeleteKey, setPendingDeleteKey] = useState<string | null>(null);
  const profiles = rows.filter(
    (r) => !r.deleted && r.record_key.startsWith("profile:"),
  );
  const [preferenceDirty, setPreferenceDirty] = useState<string[]>([]);

  async function refresh() {
    if (syncedTimerRef.current) clearTimeout(syncedTimerRef.current);
    setBusy(true);
    setSyncState("syncing");
    setSyncFeedback(null);
    try {
      const result = await basicSyncRpc("read_basic_sync", userId);
      if (result.error) throw result.error;
      const fresh = result.data as SyncRecord[];
      setRows(fresh);
      setLoadFailed(false);
      setLastSyncedAt(new Date());
      if (!dirty) {
        const next =
          fresh.find((r) => r.record_key === selected && !r.deleted) ??
          fresh.find((r) => !r.deleted && r.record_key.startsWith("profile:"));
        setSelected(next?.record_key ?? null);
        setDraft(next?.payload ?? null);
        if (!next && mode === "editor") router.replace("/dashboard/profiles");
      }
      setSyncState("synced");
      syncedTimerRef.current = setTimeout(() => {
        setSyncState("idle");
      }, 2400);
      if (dirty && selected) {
        setRows((current) =>
          current.map((r) =>
            r.record_key === selected
              ? (rows.find((old) => old.record_key === selected) ?? r)
              : r,
          ),
        );
      }
    } catch (error) {
      setSyncState("error");
      triggerFeedback(
        error instanceof Error
          ? error.message
          : "Could not load profiles. Check connection.",
        "error",
      );
      syncedTimerRef.current = setTimeout(() => {
        setSyncState("idle");
      }, 3500);
    } finally {
      setBusy(false);
    }
  }

  async function save(
    key: string,
    payload: SyncPayload,
    deleted = false,
    expected?: number,
  ) {
    setBusy(true);
    try {
      const revision =
        expected ?? rows.find((r) => r.record_key === key)?.revision ?? 0;
      const result = await basicSyncRpc("write_basic_sync", userId, {
        p_key: key,
        p_expected_revision: revision,
        p_payload: payload,
        p_deleted: deleted,
      });

      if (result.error) {
        if (["40001", "PT409"].includes(result.error.code)) {
          const latest = await basicSyncRpc("read_basic_sync", userId);
          if (latest.error) throw latest.error;
          setConflict({
            key,
            payload,
            deleted,
            remote:
              (latest.data as SyncRecord[]).find((r) => r.record_key === key) ??
              null,
          });
          triggerFeedback("Conflict detected with another device.", "warn");
          return;
        }
        throw new Error(result.error.message);
      }

      const saved = result.data as SyncRecord;
      setRows((current) => [
        ...current.filter((r) => r.record_key !== key),
        saved,
      ]);

      if (key.startsWith("profile:")) {
        setDirty(false);
        setPendingDelete(false);
        if (deleted) setPendingDeleteKey(null);
        if (deleted) {
          const remaining = profiles.filter((p) => p.record_key !== key);
          if (remaining.length > 0) {
            setSelected(remaining[0].record_key);
            setDraft(remaining[0].payload);
          } else {
            setSelected(null);
            setDraft(null);
          }
          if (mode === "editor") router.replace("/dashboard/profiles");
        } else {
          setSelected(key);
          setDraft(payload);
          if (mode === "editor" && initialDraft) {
            router.replace(`/dashboard/profiles/${key.slice("profile:".length)}`);
          }
        }
      }

      setPreferenceDirty((current) =>
        current.filter((name) => `setting:${name}` !== key),
      );
      setConflict(null);
      setLastSyncedAt(new Date());
      setSyncState("synced");
      if (syncedTimerRef.current) clearTimeout(syncedTimerRef.current);
      syncedTimerRef.current = setTimeout(() => {
        setSyncState("idle");
      }, 2400);
    } catch (error) {
      triggerFeedback(
        error instanceof Error ? error.message : "Could not save profile.",
        "error",
      );
    } finally {
      setBusy(false);
    }
  }

  function backToProfiles() {
    router.push("/dashboard/profiles");
  }

  function update(key: string, value: unknown) {
    setDraft((current) => ({ ...current, [key]: value }));
    setDirty(true);
  }


  return (
    <div className="space-y-5">
      {mode === "editor" ? (
        <button type="button" onClick={backToProfiles} disabled={busy} className="inline-flex min-h-9 items-center gap-2 rounded-lg px-2 text-sm font-medium text-ink-secondary transition-[color,background-color] duration-150 hover:bg-white/[0.04] hover:text-ink active:scale-[0.97] disabled:cursor-not-allowed disabled:opacity-50">
          <ArrowLeft aria-hidden="true" className="size-4" /> Back to profiles
        </button>
      ) : null}
      {heading}
      {/* ── Top Sync Overview Strip ────────────────────────────────────── */}
      <Deck className="overflow-hidden">
        <div className="flex flex-col gap-3 p-4 sm:flex-row sm:items-center sm:justify-between">
          <div className="flex items-center gap-3">
            <span className="flex size-9 shrink-0 items-center justify-center rounded-xl border border-brand-400/20 bg-brand-400/10 text-brand-300 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.15)]">
              <Cloud className="size-4.5" aria-hidden="true" />
            </span>
            <div>
              <div className="flex items-center gap-2">
                <span className="text-sm font-semibold text-ink">
                  Cloud sync
                </span>
                {dirty ? (
                  <Chip tone="warn">Unsaved changes</Chip>
                ) : syncState === "syncing" ? (
                  <Chip tone="brand">
                    <span className="inline-block size-1.5 animate-pulse rounded-full bg-brand-400" />
                    Syncing…
                  </Chip>
                ) : (
                  <Chip tone="ok">
                    <span className="inline-block size-1.5 rounded-full bg-ok" />
                    Live sync active
                  </Chip>
                )}
              </div>
              <p className="mt-0.5 flex flex-wrap items-center gap-x-2 text-xs text-ink-secondary">
                <span>
                  Profiles, context, and preferences sync seamlessly across
                  desktop and web.
                </span>
                {lastSyncedAt ? (
                  <span className="font-mono text-[11px] text-ink-tertiary">
                    · Last synced {formatSyncTime(lastSyncedAt)}
                  </span>
                ) : null}
              </p>
            </div>
          </div>

          <div className="flex items-center gap-2.5">
            {/* Warning or Error notice */}
            {syncFeedback ? (
              <div
                role="status"
                className={cn(
                  "inline-flex items-center gap-1.5 rounded-lg px-2.5 py-1 text-xs font-medium animate-in fade-in zoom-in-95 duration-150",
                  syncFeedback.type === "error"
                    ? "border border-danger/30 bg-danger/10 text-danger"
                    : "border border-warn/30 bg-warn/10 text-warn",
                )}
              >
                <AlertCircle className="size-3.5 shrink-0" />
                <span>{syncFeedback.text}</span>
                <button
                  type="button"
                  onClick={() => setSyncFeedback(null)}
                  className="ml-1 text-ink-tertiary transition-colors hover:text-ink"
                  aria-label="Dismiss message"
                >
                  ✕
                </button>
              </div>
            ) : null}

            {/* Ecosystem Device Marks */}
            <div
              className="flex items-center gap-1.5 rounded-lg border border-hairline-subtle bg-white/[0.02] px-2.5 py-1 text-ink-tertiary"
              aria-label="Supported platforms: macOS, Windows, Web"
            >
              <span
                title="macOS desktop app"
                className="flex items-center transition-colors hover:text-ink"
              >
                <AppleIcon size={12.5} />
              </span>
              <span className="text-[10px] text-ink-faint">·</span>
              <span
                title="Windows desktop app"
                className="flex items-center transition-colors hover:text-ink"
              >
                <WindowsIcon size={11.5} />
              </span>
              <span className="text-[10px] text-ink-faint">·</span>
              <span
                title="Web dashboard"
                className="flex items-center transition-colors hover:text-ink"
              >
                <Globe className="size-3.5" />
              </span>
            </div>

            {/* Tactile stateful Refresh button */}
            <Button
              tone="outline"
              disabled={busy || Boolean(conflict) || preferenceDirty.length > 0}
              onClick={() => void refresh()}
              className={cn(
                "h-8 min-w-[88px] justify-center rounded-lg text-xs font-medium transition-[background-color,border-color,color,box-shadow,transform] duration-200 ease-out active:scale-[0.97]",
                syncState === "synced" &&
                  "border-ok/40 bg-ok/[0.08] text-ok shadow-[0_0_12px_rgba(52,211,153,0.12)]",
                syncState === "error" &&
                  "border-danger/40 bg-danger/[0.08] text-danger shadow-[0_0_12px_rgba(244,63,94,0.12)]",
              )}
            >
              {syncState === "syncing" ? (
                <>
                  <RefreshCw
                    className="size-3.5 animate-spin text-brand-300 motion-reduce:animate-none"
                    aria-hidden="true"
                  />
                  <span>Syncing…</span>
                </>
              ) : syncState === "synced" ? (
                <>
                  <CheckCircle2
                    className="size-3.5 text-ok"
                    aria-hidden="true"
                  />
                  <span>Synced</span>
                </>
              ) : syncState === "error" ? (
                <>
                  <AlertCircle
                    className="size-3.5 text-danger"
                    aria-hidden="true"
                  />
                  <span>Failed</span>
                </>
              ) : (
                <>
                  <RefreshCw
                    className="size-3.5 text-ink-secondary"
                    aria-hidden="true"
                  />
                  <span>Refresh</span>
                </>
              )}
            </Button>
          </div>
        </div>
      </Deck>

      {/* ── Conflict Resolution Callout ─────────────────────────────────── */}
      {conflict ? (
        <div
          ref={conflictRef}
          tabIndex={-1}
          role="region"
          aria-label="Review conflicting versions"
          className="rounded-2xl border border-brand-400/60 bg-gradient-to-b from-brand-500/[0.08] to-surface-overlay p-5 shadow-panel"
        >
          <div className="flex items-center gap-2 text-brand-300">
            <AlertCircle className="size-4.5" />
            <h3 className="font-display text-sm font-bold text-ink">
              Review conflicting versions
            </h3>
          </div>
          <p className="mt-1 text-xs text-ink-secondary">
            {conflict.deleted || conflict.remote?.deleted
              ? conflict.deleted
                ? "Your local draft deletes this profile, but a remote version exists."
                : "The cloud version deleted this profile, but you have unsaved edits."
              : "This record was updated on another client while you were editing. Choose which state to keep."}
          </p>

          <div className="mt-4 grid gap-3 md:grid-cols-2">
            {["local", "remote"].map((side) => (
              <div
                key={side}
                className="rounded-xl border border-hairline bg-surface-sunken p-3.5"
              >
                <div className="flex items-center justify-between">
                  <h4 className="text-xs font-semibold text-ink">
                    {side === "local" ? "Your local draft" : "Cloud version"}
                  </h4>
                  <Chip tone={side === "local" ? "brand" : "idle"}>
                    {side === "local" ? "Local" : "Cloud"}
                  </Chip>
                </div>
                <dl className="mt-2.5 max-h-56 space-y-2.5 overflow-y-auto pr-1 text-xs">
                  {syncConflictFields(
                    conflict.payload,
                    conflict.remote?.payload ?? null,
                  ).map((field) => (
                    <div
                      key={field.label}
                      className="border-b border-hairline-subtle pb-2"
                    >
                      <dt className="text-ink-tertiary">{field.label}</dt>
                      <dd className="mt-0.5 whitespace-pre-wrap break-words font-medium text-ink">
                        {side === "local" ? field.local : field.remote}
                      </dd>
                    </div>
                  ))}
                </dl>
              </div>
            ))}
          </div>

          <div className="mt-4 flex flex-wrap gap-2">
            <Button
              tone="brand"
              disabled={busy}
              onClick={() =>
                void save(
                  conflict.key,
                  conflict.payload,
                  conflict.deleted,
                  conflict.remote?.revision ?? 0,
                )
              }
            >
              Keep my local version
            </Button>
            <Button
              tone="outline"
              disabled={busy}
              onClick={() => {
                const r = conflict.remote;
                setRows((current) => [
                  ...current.filter((x) => x.record_key !== conflict.key),
                  ...(r ? [r] : []),
                ]);
                if (conflict.key.startsWith("profile:")) {
                  setDraft(r && !r.deleted ? r.payload : null);
                  setDirty(false);
                }
                setPreferenceDirty((current) =>
                  current.filter((name) => `setting:${name}` !== conflict.key),
                );
                setConflict(null);
                setSyncState("synced");
                if (syncedTimerRef.current)
                  clearTimeout(syncedTimerRef.current);
                syncedTimerRef.current = setTimeout(() => {
                  setSyncState("idle");
                }, 2400);
              }}
            >
              Use cloud version
            </Button>
          </div>
        </div>
      ) : null}

      {mode === "profiles" ? (
        <section aria-label="Interview profiles" className="space-y-4">
          <div className="flex items-center justify-between gap-3">
            <div>
              <h2 className="text-sm font-semibold text-ink">Profiles <span className="ml-1 text-ink-tertiary">{profiles.length}</span></h2>
              <p className="mt-1 text-xs text-ink-tertiary">Your role-specific context presets</p>
            </div>
            <Link href="/dashboard/profiles/new" aria-disabled={busy || loadFailed || Boolean(conflict)} className="inline-flex h-8.5 items-center justify-center gap-1.5 rounded-lg bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] px-3 text-[12px] font-semibold text-brand-fg shadow-btn-3d transition-all hover:-translate-y-0.5 hover:shadow-btn-3d-hover aria-disabled:pointer-events-none aria-disabled:opacity-60"><Plus className="size-3.5" /> New profile</Link>
          </div>
          {profiles.length ? (
            <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-3">
              {profiles.map((row) => {
                const id = row.record_key.slice("profile:".length);
                const name = String(row.payload.profileName || "Untitled profile");
                const subtitle = String(row.payload.role || row.payload.companyName || row.payload.industry || "General context");
                const meetingType = String(row.payload.meetingType || "Interview");
                const normalizedType = meetingType.toLowerCase();
                const artwork = normalizedType.includes("presentation") || normalizedType.includes("workshop")
                  ? "/images/profiles/demo-project-review.webp"
                  : normalizedType.includes("interview")
                    ? "/images/profiles/demo-team-sync.webp"
                    : "/images/profiles/demo-client-call.webp";
                return (
                  <article key={row.record_key} className="group relative overflow-visible rounded-2xl border border-hairline bg-surface-overlay p-4 transition-[border-color,transform,box-shadow] duration-200 hover:-translate-y-0.5 hover:border-brand-400/35 hover:shadow-panel motion-reduce:transform-none">
                    <div className="relative mb-4 h-36 overflow-hidden rounded-xl border border-white/10 bg-[#111]">
                      <Image src={artwork} alt="" aria-hidden="true" width={724} height={444} unoptimized className="h-full w-full object-cover transition-transform duration-500 group-hover:scale-105 motion-reduce:transform-none motion-reduce:transition-none" />
                      <div aria-hidden="true" className="absolute inset-0 bg-gradient-to-t from-[#101010]/80 via-transparent to-black/5" />
                      <span className="absolute bottom-2.5 left-2.5 rounded-full border border-white/15 bg-black/35 px-2.5 py-1 text-[10px] font-semibold text-white/90 backdrop-blur-sm">{meetingType}</span>
                      <span aria-hidden="true" className="absolute right-3 top-3 size-1.5 rounded-full bg-white/70 shadow-[0_0_12px_rgba(255,255,255,.8)]" />
                    </div>
                    <div className="flex items-start justify-between gap-2">
                      <div className="min-w-0">
                        <h3 className="truncate text-sm font-semibold text-ink">{name}</h3>
                        <p className="mt-1 truncate text-xs text-ink-secondary">{subtitle}</p>
                      </div>
                      <details className="relative shrink-0">
                        <summary aria-label={`Actions for ${name}`} className="flex size-8 cursor-pointer list-none items-center justify-center rounded-lg text-ink-tertiary hover:bg-white/[0.07] hover:text-ink focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-400 [&::-webkit-details-marker]:hidden"><MoreHorizontal className="size-4" /></summary>
                        <div className="absolute right-0 top-9 z-20 w-44 rounded-xl border border-hairline bg-surface-overlay p-1.5 shadow-panel">
                          <Link href={`/dashboard/profiles/${id}`} className="flex items-center gap-2 rounded-lg px-2.5 py-2 text-xs font-medium text-ink-secondary hover:bg-white/[0.06] hover:text-ink"><Pencil className="size-3.5" /> Edit profile</Link>
                          <Link href={`/dashboard/profiles/new?duplicate=${id}`} className="flex items-center gap-2 rounded-lg px-2.5 py-2 text-xs font-medium text-ink-secondary hover:bg-white/[0.06] hover:text-ink"><Copy className="size-3.5" /> Duplicate profile</Link>
                          <button type="button" disabled={busy || Boolean(conflict)} onClick={(event) => { setPendingDeleteKey(pendingDeleteKey === row.record_key ? null : row.record_key); event.currentTarget.closest("details")?.removeAttribute("open"); }} className="flex w-full items-center gap-2 rounded-lg px-2.5 py-2 text-xs font-medium text-danger hover:bg-danger/[0.08] disabled:opacity-50"><Trash2 className="size-3.5" /> Delete profile</button>
                        </div>
                      </details>
                    </div>
                    {pendingDeleteKey === row.record_key ? <div className="mt-4 rounded-xl border border-danger/25 bg-danger/[0.05] p-3" role="alert"><p className="text-xs font-medium text-ink">Delete “{name}”?</p><p className="mt-1 text-[11px] text-ink-tertiary">This removes the profile from your synced devices.</p><div className="mt-3 flex gap-2"><Button tone="danger" className="h-7 px-2.5 text-xs" disabled={busy} onClick={() => void save(row.record_key, {}, true, row.revision)}>Delete</Button><Button tone="outline" className="h-7 px-2.5 text-xs" disabled={busy} onClick={() => setPendingDeleteKey(null)}>Cancel</Button></div></div> : null}
                  </article>
                );
              })}
            </div>
          ) : loadFailed ? (
            <Deck className="flex min-h-[360px] flex-col items-center justify-center p-8 text-center"><div className="flex size-12 items-center justify-center rounded-2xl border border-danger/20 bg-danger/[0.06] text-danger"><AlertCircle className="size-5" /></div><h3 className="mt-4 text-base font-semibold text-ink">Profiles couldn’t load</h3><p className="mt-1 max-w-sm text-sm leading-relaxed text-ink-tertiary">Check your connection and retry. Your saved profiles remain in the cloud.</p><Button tone="outline" className="mt-5" disabled={busy} onClick={() => void refresh()}><RefreshCw className="size-3.5" /> Try again</Button></Deck>
          ) : (
            <Deck className="flex min-h-[440px] flex-col items-center justify-center overflow-hidden px-6 py-10 text-center sm:min-h-[500px]">
              <div className="max-w-xl"><h3 className="font-display text-xl font-bold text-ink sm:text-2xl">Prepare for your next interview</h3><p className="mx-auto mt-2 max-w-lg text-sm leading-relaxed text-ink-secondary">Add your experience, target role, and relevant context so Copilot can deliver sharper, more personal answers.</p></div>
              <div className="profile-demo-stage relative my-5 h-[190px] w-full max-w-[760px] sm:h-[230px]" aria-hidden="true">
                <article className="profile-demo-card profile-demo-card-left absolute left-1/2 top-[6%] flex h-[83%] w-[35%] flex-col rounded-2xl border border-white/15 bg-[#151515] p-2.5 text-left shadow-[0_18px_35px_rgba(0,0,0,.28)] sm:p-3">
                  <div className="relative min-h-0 flex-1 overflow-hidden rounded-xl border border-white/10">
                    <Image src="/images/profiles/demo-team-sync.webp" alt="" fill sizes="(max-width: 640px) 35vw, 250px" unoptimized className="object-cover" />
                  </div>
                  <p className="mt-2 truncate text-[clamp(9px,1.5vw,13px)] font-semibold leading-tight text-white/95">Product Ops Lead</p>
                  <p className="mt-1 truncate text-[clamp(8px,1.3vw,11px)] leading-tight text-white/60">Acme Studio</p>
                </article>
                <article className="profile-demo-card profile-demo-card-center absolute left-1/2 top-[6%] flex h-[83%] w-[35%] flex-col rounded-2xl border border-white/20 bg-[#171717] p-2.5 text-left shadow-[0_20px_42px_rgba(0,0,0,.38)] sm:p-3">
                  <div className="relative min-h-0 flex-1 overflow-hidden rounded-xl border border-white/10">
                    <Image src="/images/profiles/demo-project-review.webp" alt="" fill sizes="(max-width: 640px) 35vw, 260px" unoptimized className="object-cover" />
                  </div>
                  <p className="mt-2 truncate text-[clamp(9px,1.5vw,13px)] font-semibold leading-tight text-white/95">Engineering Manager</p>
                  <p className="mt-1 truncate text-[clamp(8px,1.3vw,11px)] leading-tight text-white/60">Northstar Labs</p>
                </article>
                <article className="profile-demo-card profile-demo-card-right absolute left-1/2 top-[6%] flex h-[83%] w-[35%] flex-col rounded-2xl border border-white/15 bg-[#151515] p-2.5 text-left shadow-[0_18px_35px_rgba(0,0,0,.28)] sm:p-3">
                  <div className="relative min-h-0 flex-1 overflow-hidden rounded-xl border border-white/10">
                    <Image src="/images/profiles/demo-client-call.webp" alt="" fill sizes="(max-width: 640px) 35vw, 250px" unoptimized className="object-cover" />
                  </div>
                  <p className="mt-2 truncate text-[clamp(9px,1.5vw,13px)] font-semibold leading-tight text-white/95">Client Partner</p>
                  <p className="mt-1 truncate text-[clamp(8px,1.3vw,11px)] leading-tight text-white/60">Meridian Co.</p>
                </article>
              </div>
              <Link href="/dashboard/profiles/new" className="inline-flex h-11 items-center justify-center gap-2 rounded-xl bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] px-6 text-sm font-semibold text-brand-fg shadow-btn-3d transition-all hover:-translate-y-0.5 hover:shadow-btn-3d-hover"><Plus className="size-4" /> New profile</Link>
            </Deck>
          )}
        </section>
      ) : null}

      <div className={mode === "editor" ? "space-y-4" : "hidden"}>
        {/* Right Column: Active Profile Editor Form */}
        {mode === "editor" && draft && selected ? (
          <form
            className={cn(
              DECK,
              "flex h-full min-h-[380px] flex-col overflow-hidden",
            )}
            onSubmit={(e) => {
              e.preventDefault();
              void save(selected, draft);
            }}
          >
            <DeckHeader
              title={String(draft.profileName || "Untitled profile")}
              label={String(draft.meetingType || "Interview")}
            >
              <div className="flex items-center gap-2">
                {dirty ? (
                  <span className="flex items-center gap-1.5 text-[11.5px] font-medium text-warn">
                    <span className="size-1.5 animate-pulse rounded-full bg-warn" />
                    Unsaved changes
                  </span>
                ) : (
                  <span className="flex items-center gap-1.5 text-[11.5px] font-medium text-ok">
                    <span className="size-1.5 rounded-full bg-ok" />
                    Synced
                  </span>
                )}

                {dirty ? (
                  <Button
                    type="button"
                    tone="outline"
                    className="h-7 px-2.5 text-xs"
                    onClick={() => {
                      const row = rows.find(
                        (r) => r.record_key === selected && !r.deleted,
                      );
                      setDraft(
                        row?.payload ? structuredClone(row.payload) : null,
                      );
                      setDirty(false);
                    }}
                  >
                    Discard
                  </Button>
                ) : null}

                <Button
                  type="submit"
                  tone="brand"
                  disabled={!dirty || busy}
                  loading={busy}
                  className="h-7 px-3 text-xs"
                >
                  Save
                </Button>
              </div>
            </DeckHeader>

            <fieldset
              disabled={busy || loadFailed || Boolean(conflict)}
              className="flex-1 space-y-6 p-5 disabled:opacity-60"
            >
              {/* ── Sub-section 1: General Info & Target ────────────────── */}
              <div className="space-y-3.5">
                <h3 className="flex items-center gap-2 text-[12.5px] font-semibold text-ink-secondary uppercase tracking-wider font-mono">
                  <Briefcase className="size-3.5 text-brand-300" />
                  Target & Basic Setup
                </h3>

                <div className="grid gap-3 sm:grid-cols-2">
                  {textFields
                    .filter(
                      ({ key }) =>
                        key === "profileName" ||
                        draft.meetingType === "Interview",
                    )
                    .map(({ key, label, placeholder, required }) => (
                      <div key={key} className="space-y-1">
                        <label className="text-xs font-medium text-ink-secondary">
                          {label}{" "}
                          {required ? (
                            <span className="text-brand-300">*</span>
                          ) : null}
                        </label>
                        <input
                          className={inputClass}
                          required={required}
                          maxLength={key === "profileName" ? 120 : 2000}
                          placeholder={placeholder}
                          value={String(draft[key] ?? "")}
                          onChange={(e) => update(key, e.target.value)}
                        />
                      </div>
                    ))}

                  <div className="space-y-1">
                    <label className="text-xs font-medium text-ink-secondary">
                      Meeting type
                    </label>
                    <ProfileSelect
                      aria-label="Meeting type"
                      className={inputClass}
                      value={String(draft.meetingType ?? "Interview")}
                      onValueChange={(value) => update("meetingType", value)}
                    >
                      {MEETING_TYPES.map((type) => (
                        <option key={type} value={type}>
                          {type}
                        </option>
                      ))}
                    </ProfileSelect>
                  </div>

                  <div className="space-y-1">
                    <label className="text-xs font-medium text-ink-secondary">
                      Answer language
                    </label>
                    <ProfileSelect
                      aria-label="Answer language"
                      className={inputClass}
                      value={String(draft.interviewLanguage ?? "en")}
                      onValueChange={(value) =>
                        update("interviewLanguage", value)
                      }
                    >
                      {!languageOptions.some(
                        (opt) => opt.value === draft.interviewLanguage,
                      ) ? (
                        <option value={String(draft.interviewLanguage)}>
                          {String(draft.interviewLanguage)}
                        </option>
                      ) : null}
                      {languageOptions.map((opt) => (
                        <option key={opt.value} value={opt.value}>
                          {opt.label}
                        </option>
                      ))}
                    </ProfileSelect>
                  </div>
                </div>
              </div>

              {/* ── Sub-section 2: Tone & Output Formatting ─────────────── */}
              <div className="space-y-3.5 border-t border-hairline-subtle pt-4">
                <h3 className="flex items-center gap-2 text-[12.5px] font-semibold text-ink-secondary uppercase tracking-wider font-mono">
                  <SlidersHorizontal className="size-3.5 text-brand-300" />
                  Response Style & Length
                </h3>

                <div className="grid gap-3 sm:grid-cols-2">
                  <div className="space-y-1">
                    <label className="text-xs font-medium text-ink-secondary">
                      Response tone
                    </label>
                    <ProfileSelect
                      aria-label="Response tone"
                      className={inputClass}
                      value={String(draft.tone ?? "Balanced")}
                      onValueChange={(value) => update("tone", value)}
                    >
                      {TONES.map((tone) => (
                        <option key={tone} value={tone}>
                          {tone}
                        </option>
                      ))}
                    </ProfileSelect>
                  </div>

                  <div className="space-y-1">
                    <label className="text-xs font-medium text-ink-secondary">
                      Response length
                    </label>
                    <ProfileSelect
                      aria-label="Response length"
                      className={inputClass}
                      value={String(draft.length ?? "Detailed & Thorough")}
                      onValueChange={(value) => update("length", value)}
                    >
                      {LENGTHS.map((len) => (
                        <option key={len} value={len}>
                          {len}
                        </option>
                      ))}
                    </ProfileSelect>
                  </div>
                </div>

                {/* Output switches */}
                {draft.meetingType === "Client / Support Call" ? (
                  <p className="text-xs text-ink-secondary">
                    Client calls use plain, clear prose. Bullet points and
                    concise formatting are applied automatically.
                  </p>
                ) : (
                  <div className="grid gap-3 sm:grid-cols-2 pt-1">
                    <label className="flex cursor-pointer items-center justify-between rounded-xl border border-hairline bg-white/[0.015] p-3 transition-colors hover:bg-white/[0.03]">
                      <div>
                        <span className="block text-xs font-semibold text-ink">
                          Use bullet points
                        </span>
                        <span className="mt-0.5 block text-[11px] text-ink-tertiary">
                          Structure answers into scannable lists
                        </span>
                      </div>
                      <input
                        type="checkbox"
                        role="switch"
                        aria-label="Use bullet points"
                        checked={Boolean(draft.useBulletPoints)}
                        onChange={(e) =>
                          update("useBulletPoints", e.target.checked)
                        }
                        className="peer sr-only"
                      />
                      <span
                        aria-hidden="true"
                        className="relative h-5 w-9 shrink-0 rounded-full bg-white/15 transition-colors after:absolute after:left-0.5 after:top-0.5 after:size-4 after:rounded-full after:bg-white after:shadow-sm after:transition-transform peer-checked:bg-brand-400 peer-checked:shadow-[0_0_8px_rgba(255,85,0,0.4)] peer-checked:after:translate-x-4 peer-focus-visible:ring-2 peer-focus-visible:ring-brand-400"
                      />
                    </label>

                    <label className="flex cursor-pointer items-center justify-between rounded-xl border border-hairline bg-white/[0.015] p-3 transition-colors hover:bg-white/[0.03]">
                      <div>
                        <span className="block text-xs font-semibold text-ink">
                          Simple language
                        </span>
                        <span className="mt-0.5 block text-[11px] text-ink-tertiary">
                          Avoid verbose or academic vocabulary
                        </span>
                      </div>
                      <input
                        type="checkbox"
                        role="switch"
                        aria-label="Use simple language"
                        checked={Boolean(draft.simpleLanguage)}
                        onChange={(e) =>
                          update("simpleLanguage", e.target.checked)
                        }
                        className="peer sr-only"
                      />
                      <span
                        aria-hidden="true"
                        className="relative h-5 w-9 shrink-0 rounded-full bg-white/15 transition-colors after:absolute after:left-0.5 after:top-0.5 after:size-4 after:rounded-full after:bg-white after:shadow-sm after:transition-transform peer-checked:bg-brand-400 peer-checked:shadow-[0_0_8px_rgba(255,85,0,0.4)] peer-checked:after:translate-x-4 peer-focus-visible:ring-2 peer-focus-visible:ring-brand-400"
                      />
                    </label>
                  </div>
                )}
              </div>

              {/* ── Sub-section 3: Context Materials (Tabbed) ──────────── */}
              <div className="space-y-3 border-t border-hairline-subtle pt-4">
                <div className="flex items-center justify-between">
                  <h3 className="flex items-center gap-2 text-[12.5px] font-semibold text-ink-secondary uppercase tracking-wider font-mono">
                    <FileText className="size-3.5 text-brand-300" />
                    Context Materials
                  </h3>
                </div>

                {/* Tab selector */}
                <div
                  className="flex flex-wrap gap-1 rounded-xl border border-hairline-subtle bg-surface-sunken p-1 text-xs"
                  role="tablist"
                >
                  {draft.meetingType === "Interview" ? (
                    <>
                      {[
                        { id: "resume", label: "CV / Resume" },
                        { id: "job", label: "Job Description" },
                        { id: "instructions", label: "Custom Instructions" },
                      ].map((tab) => (
                        <button
                          key={tab.id}
                          type="button"
                          role="tab"
                          aria-selected={activeTab === tab.id}
                          onClick={() => setActiveTab(tab.id)}
                          className={cn(
                            "rounded-lg px-3 py-1.5 font-medium transition-[background-color,color] duration-150",
                            activeTab === tab.id
                              ? "bg-white/[0.08] text-ink shadow-[inset_0_1px_0_0_rgba(255,255,255,0.1)]"
                              : "text-ink-tertiary hover:text-ink-secondary",
                          )}
                        >
                          {tab.label}
                        </button>
                      ))}
                    </>
                  ) : (
                    <>
                      {[
                        { id: "goal", label: "Meeting Goal" },
                        { id: "agenda", label: "Agenda & Topics" },
                        { id: "reference", label: "Reference Material" },
                        { id: "boundaries", label: "Boundaries & Rules" },
                        { id: "instructions", label: "Instructions" },
                      ].map((tab) => (
                        <button
                          key={tab.id}
                          type="button"
                          role="tab"
                          aria-selected={activeTab === tab.id}
                          onClick={() => setActiveTab(tab.id)}
                          className={cn(
                            "rounded-lg px-3 py-1.5 font-medium transition-[background-color,color] duration-150",
                            activeTab === tab.id
                              ? "bg-white/[0.08] text-ink shadow-[inset_0_1px_0_0_rgba(255,255,255,0.1)]"
                              : "text-ink-tertiary hover:text-ink-secondary",
                          )}
                        >
                          {tab.label}
                        </button>
                      ))}
                    </>
                  )}
                </div>

                {/* Tab content textareas */}
                {draft.meetingType === "Interview" ? (
                  <>
                    {activeTab === "resume" ? (
                      <div className="space-y-1.5">
                        <div className="flex items-center justify-between text-xs text-ink-secondary">
                          <span>
                            Paste your resume, projects, or background summary:
                          </span>
                          <span
                            className={cn(NUM, "text-[11px] text-ink-tertiary")}
                          >
                            {String(
                              draft.resumeText ?? "",
                            ).length.toLocaleString()}{" "}
                            / 180,000
                          </span>
                        </div>
                        <textarea
                          rows={6}
                          maxLength={180000}
                          placeholder="Include education, career history, technical stack, and achievements. Meeting Flow cites this when generating answers."
                          className={cn(
                            inputClass,
                            "h-auto min-h-36 py-3 font-sans text-xs leading-relaxed",
                          )}
                          value={String(draft.resumeText ?? "")}
                          onChange={(e) => update("resumeText", e.target.value)}
                        />
                      </div>
                    ) : null}

                    {activeTab === "job" ? (
                      <div className="space-y-1.5">
                        <div className="flex items-center justify-between text-xs text-ink-secondary">
                          <span>
                            Paste target job posting or specifications:
                          </span>
                          <span
                            className={cn(NUM, "text-[11px] text-ink-tertiary")}
                          >
                            {String(
                              draft.jobDescription ?? "",
                            ).length.toLocaleString()}{" "}
                            / 180,000
                          </span>
                        </div>
                        <textarea
                          rows={6}
                          maxLength={180000}
                          placeholder="Paste the job description, required skills, and qualifications. The AI aligns its phrasing with the employer's expectations."
                          className={cn(
                            inputClass,
                            "h-auto min-h-36 py-3 font-sans text-xs leading-relaxed",
                          )}
                          value={String(draft.jobDescription ?? "")}
                          onChange={(e) =>
                            update("jobDescription", e.target.value)
                          }
                        />
                      </div>
                    ) : null}

                    {activeTab === "instructions" ? (
                      <div className="space-y-1.5">
                        <div className="flex items-center justify-between text-xs text-ink-secondary">
                          <span>Custom instructions / special notes:</span>
                          <span
                            className={cn(NUM, "text-[11px] text-ink-tertiary")}
                          >
                            {String(
                              draft.extraContext ?? "",
                            ).length.toLocaleString()}{" "}
                            / 180,000
                          </span>
                        </div>
                        <textarea
                          rows={6}
                          maxLength={180000}
                          placeholder="e.g. Focus on distributed systems; do not mention salary until asked; highlight leadership over management."
                          className={cn(
                            inputClass,
                            "h-auto min-h-36 py-3 font-sans text-xs leading-relaxed",
                          )}
                          value={String(draft.extraContext ?? "")}
                          onChange={(e) =>
                            update("extraContext", e.target.value)
                          }
                        />
                      </div>
                    ) : null}
                  </>
                ) : (
                  <>
                    {["goal", "agenda", "reference", "boundaries"].includes(
                      activeTab,
                    ) ? (
                      <div className="space-y-1.5">
                        <div className="flex items-center justify-between text-xs text-ink-secondary capitalize">
                          <span>{activeTab} details:</span>
                          <span
                            className={cn(NUM, "text-[11px] text-ink-tertiary")}
                          >
                            {String(
                              (
                                draft.meetingContext as Record<
                                  string,
                                  string
                                > | null
                              )?.[activeTab] ?? "",
                            ).length.toLocaleString()}{" "}
                            / 10,000
                          </span>
                        </div>
                        <textarea
                          rows={6}
                          maxLength={10000}
                          placeholder={`Enter ${activeTab} content for this conversation...`}
                          className={cn(
                            inputClass,
                            "h-auto min-h-36 py-3 font-sans text-xs leading-relaxed",
                          )}
                          value={String(
                            (
                              draft.meetingContext as Record<
                                string,
                                string
                              > | null
                            )?.[activeTab] ?? "",
                          )}
                          onChange={(e) =>
                            update("meetingContext", {
                              ...((draft.meetingContext as object) ?? {}),
                              [activeTab]: e.target.value,
                            })
                          }
                        />
                      </div>
                    ) : (
                      <div className="space-y-1.5">
                        <div className="flex items-center justify-between text-xs text-ink-secondary">
                          <span>Additional instructions:</span>
                          <span
                            className={cn(NUM, "text-[11px] text-ink-tertiary")}
                          >
                            {String(
                              draft.extraContext ?? "",
                            ).length.toLocaleString()}{" "}
                            / 180,000
                          </span>
                        </div>
                        <textarea
                          rows={6}
                          maxLength={180000}
                          placeholder="Additional rules or context notes..."
                          className={cn(
                            inputClass,
                            "h-auto min-h-36 py-3 font-sans text-xs leading-relaxed",
                          )}
                          value={String(draft.extraContext ?? "")}
                          onChange={(e) =>
                            update("extraContext", e.target.value)
                          }
                        />
                      </div>
                    )}
                  </>
                )}
              </div>

              {/* ── Danger Zone: Delete Profile ─────────────────────────── */}
              {rows.some((r) => r.record_key === selected && !r.deleted) ? <div className="border-t border-hairline-subtle pt-4">
                {pendingDelete ? (
                  <div className="flex flex-col gap-3 rounded-xl border border-danger/30 bg-danger/[0.04] p-3.5 sm:flex-row sm:items-center sm:justify-between">
                    <div>
                      <p className="text-xs font-semibold text-danger">
                        Delete this profile?
                      </p>
                      <p className="mt-0.5 text-[11.5px] text-ink-tertiary">
                        This deletes saved cloud text across all your synced
                        desktop apps.
                      </p>
                    </div>
                    <div className="flex items-center gap-2">
                      <Button
                        type="button"
                        tone="danger"
                        disabled={busy}
                        onClick={() => void save(selected, {}, true)}
                      >
                        Confirm Delete
                      </Button>
                      <Button
                        type="button"
                        tone="outline"
                        disabled={busy}
                        onClick={() => setPendingDelete(false)}
                      >
                        Cancel
                      </Button>
                    </div>
                  </div>
                ) : (
                  <button
                    type="button"
                    onClick={() => setPendingDelete(true)}
                    className="inline-flex items-center gap-1.5 text-xs font-medium text-ink-tertiary transition-colors hover:text-danger"
                  >
                    <Trash2 className="size-3.5" />
                    <span>Delete profile</span>
                  </button>
                )}
              </div> : null}
            </fieldset>
          </form>
        ) : null}
      </div>

      {mode === "profiles" ? (
      <section id="shared-preferences" className="scroll-mt-24">
      <Deck className="overflow-hidden">
        <DeckHeader
          title="Shared preferences"
          label="Cross-device settings"
          note="These defaults sync with the macOS and Windows desktop applications"
        >
          {preferenceDirty.length > 0 ? (
            <span className="flex items-center gap-1.5 text-xs text-warn">
              <span className="size-1.5 animate-pulse rounded-full bg-warn" />
              Unsaved preferences ({preferenceDirty.length})
            </span>
          ) : (
            <span className="flex items-center gap-1.5 text-xs text-ink-tertiary">
              <span className="size-1.5 rounded-full bg-ok" />
              Preferences synced
            </span>
          )}
        </DeckHeader>

        <div className="grid gap-4 p-5 sm:grid-cols-2">
          {Object.entries(SYNC_SETTING_DEFAULTS).map(([key, fallback]) => {
            const currentRecord = rows.find(
              (r) => r.record_key === `setting:${key}`,
            );
            const val = currentRecord?.payload.value ?? fallback;

            return (
              <SettingCard
                key={`${key}:${currentRecord?.revision ?? 0}`}
                name={key}
                value={val}
                disabled={busy || loadFailed || Boolean(conflict)}
                onSave={(nextValue) =>
                  void save(`setting:${key}`, { value: nextValue })
                }
                onDirty={(isDirty) =>
                  setPreferenceDirty((curr) =>
                    isDirty
                      ? [...new Set([...curr, key])]
                      : curr.filter((name) => name !== key),
                  )
                }
              />
            );
          })}
        </div>
      </Deck>
      </section>
      ) : null}
    </div>
  );
}

function SettingCard({
  name,
  value,
  disabled,
  onSave,
  onDirty,
}: {
  name: string;
  value: unknown;
  disabled: boolean;
  onSave: (val: unknown) => void;
  onDirty: (isDirty: boolean) => void;
}) {
  const [draft, setDraft] = useState(value);
  const isDirty = draft !== value;

  function updateValue(next: unknown) {
    setDraft(next);
    onDirty(next !== value);
  }

  const meta: Record<
    string,
    {
      label: string;
      desc: string;
      icon: React.ComponentType<{ className?: string }>;
    }
  > = {
    selectedModel: {
      label: "Answer model",
      desc: "Default AI model for generating meeting answers and suggestions.",
      icon: Bot,
    },
    onboardingMeetingAudioLanguage: {
      label: "Meeting speech language",
      desc: "Expected spoken language for live audio transcription and turn detection.",
      icon: Languages,
    },
    highlightKeyLines: {
      label: "Highlight key insights",
      desc: "Visually emphasize pivotal takeaways and actionable items in meeting transcripts.",
      icon: Sparkles,
    },
    answerReadyChime: {
      label: "Answer ready chime",
      desc: "Play an audible sound prompt when a newly generated answer is ready.",
      icon: Zap,
    },
  };

  const currentMeta = meta[name] ?? {
    label: name,
    desc: "Desktop client preference",
    icon: Sparkles,
  };
  const Icon = currentMeta.icon;

  const choices =
    name === "onboardingMeetingAudioLanguage"
      ? ["Auto-detect", ...languageOptions.map((opt) => opt.label)]
      : [];

  return (
    <div
      className={cn(
        "flex flex-col justify-between rounded-xl border p-4 transition-colors",
        isDirty
          ? "border-brand-400/40 bg-brand-500/[0.02]"
          : "border-hairline bg-white/[0.015]",
      )}
    >
      <div>
        <div className="flex items-center gap-2">
          <span className="flex size-7 shrink-0 items-center justify-center rounded-lg border border-white/10 bg-white/[0.04] text-brand-300">
            <Icon className="size-3.5" />
          </span>
          <span className="text-xs font-semibold text-ink">
            {currentMeta.label}
          </span>
        </div>
        <p className="mt-1 text-[11.5px] leading-relaxed text-ink-tertiary">
          {currentMeta.desc}
        </p>
      </div>

      <div className="mt-4">
        {typeof value === "boolean" ? (
          <div className="flex items-center justify-between">
            <span className="text-xs text-ink-secondary">
              {draft ? "Enabled" : "Disabled"}
            </span>
            <label className="relative inline-flex cursor-pointer items-center">
              <input
                type="checkbox"
                role="switch"
                disabled={disabled}
                checked={Boolean(draft)}
                onChange={(e) => {
                  const checked = e.target.checked;
                  updateValue(checked);
                  // Automatically save toggles for instant delight
                  onSave(checked);
                }}
                className="peer sr-only"
              />
              <span
                aria-hidden="true"
                className="relative h-5 w-9 shrink-0 rounded-full bg-white/15 transition-colors after:absolute after:left-0.5 after:top-0.5 after:size-4 after:rounded-full after:bg-white after:shadow-sm after:transition-transform peer-checked:bg-brand-400 peer-checked:shadow-[0_0_8px_rgba(255,85,0,0.4)] peer-checked:after:translate-x-4 peer-focus-visible:ring-2 peer-focus-visible:ring-brand-400"
              />
            </label>
          </div>
        ) : name === "selectedModel" ? (
          <div className="space-y-2">
            <ProfileSelect
              aria-label={currentMeta.label}
              className={inputClass}
              disabled={disabled}
              value={String(draft)}
              onValueChange={(value) => updateValue(value)}
            >
              <option value="openai/gpt-6-luna">
                GPT-6 Luna (Recommended · Fast & Accurate)
              </option>
              <option value="deepseek/deepseek-v4-flash-0731">
                DeepSeek V4 Flash (Low Latency)
              </option>
            </ProfileSelect>
            {isDirty ? (
              <div className="flex items-center gap-2">
                <Button
                  tone="brand"
                  disabled={disabled}
                  onClick={() => onSave(draft)}
                  className="h-7 text-xs"
                >
                  Save
                </Button>
                <Button
                  tone="outline"
                  disabled={disabled}
                  onClick={() => updateValue(value)}
                  className="h-7 text-xs"
                >
                  Discard
                </Button>
              </div>
            ) : null}
          </div>
        ) : choices.length ? (
          <div className="space-y-2">
            <ProfileSelect
              aria-label={currentMeta.label}
              className={inputClass}
              disabled={disabled}
              value={String(draft)}
              onValueChange={(value) => updateValue(value)}
            >
              {!choices.includes(String(draft)) ? (
                <option>{String(draft)}</option>
              ) : null}
              {choices.map((opt) => (
                <option key={opt} value={opt}>
                  {opt === "auto" ? "Auto (match screen)" : opt}
                </option>
              ))}
            </ProfileSelect>
            {isDirty ? (
              <div className="flex items-center gap-2">
                <Button
                  tone="brand"
                  disabled={disabled}
                  onClick={() => onSave(draft)}
                  className="h-7 text-xs"
                >
                  Save
                </Button>
                <Button
                  tone="outline"
                  disabled={disabled}
                  onClick={() => updateValue(value)}
                  className="h-7 text-xs"
                >
                  Discard
                </Button>
              </div>
            ) : null}
          </div>
        ) : (
          <div className="space-y-2">
            <input
              className={inputClass}
              disabled={disabled}
              required
              maxLength={120}
              value={String(draft)}
              onChange={(e) => updateValue(e.target.value)}
            />
            {isDirty ? (
              <div className="flex items-center gap-2">
                <Button
                  tone="brand"
                  disabled={disabled}
                  onClick={() => onSave(draft)}
                  className="h-7 text-xs"
                >
                  Save
                </Button>
                <Button
                  tone="outline"
                  disabled={disabled}
                  onClick={() => updateValue(value)}
                  className="h-7 text-xs"
                >
                  Discard
                </Button>
              </div>
            ) : null}
          </div>
        )}
      </div>
    </div>
  );
}
