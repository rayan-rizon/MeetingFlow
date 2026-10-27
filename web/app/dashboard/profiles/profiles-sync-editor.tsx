"use client";

import { useEffect, useRef, useState, type ReactNode } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { AlertCircle, ArrowLeft } from "lucide-react";
import { Button, Chip, Deck, DeckHeader } from "@/components/console/kit";
import { basicSyncRpc } from "@/lib/basic-sync-client";
import {
  syncConflictFields,
  SYNC_SETTING_DEFAULTS,
  type SyncPayload,
  type SyncRecord,
} from "@/lib/basic-sync";
import { ProfileSyncOverview } from "./profile-sync-overview";
import { ProfileList } from "./profile-list";
import { ProfileForm } from "./profile-form";
import { SettingCard } from "./profile-setting-card";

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

      applySavedProfile(key, payload, deleted);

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

  function applySavedProfile(
    key: string,
    payload: SyncPayload,
    deleted: boolean,
  ) {
    if (!key.startsWith("profile:")) return;
    setDirty(false);
    setPendingDelete(false);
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

  function update(key: string, value: unknown) {
    setDraft((current) => ({ ...current, [key]: value }));
    setDirty(true);
  }

  return (
    <div className="space-y-5">
      {mode === "editor" ? (
        <Link
          href="/dashboard/profiles"
          aria-disabled={busy}
          className="inline-flex min-h-9 items-center gap-2 rounded-lg px-2 text-sm font-medium text-ink-secondary transition-[color,background-color] duration-150 hover:bg-white/[0.04] hover:text-ink active:scale-[0.97] aria-disabled:pointer-events-none aria-disabled:opacity-50"
        >
          <ArrowLeft aria-hidden="true" className="size-4" /> Back to profiles
        </Link>
      ) : null}
      {heading}
      {/* ── Top Sync Overview Strip ────────────────────────────────────── */}
      <ProfileSyncOverview
        dirty={dirty}
        syncState={syncState}
        syncFeedback={syncFeedback}
        lastSyncedAt={lastSyncedAt}
        refreshDisabled={
          busy || Boolean(conflict) || preferenceDirty.length > 0
        }
        onRefresh={() => void refresh()}
        onDismiss={() => setSyncFeedback(null)}
      />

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
        <ProfileList
          profiles={profiles}
          busy={busy}
          loadFailed={loadFailed}
          hasConflict={Boolean(conflict)}
          onRefresh={() => void refresh()}
          onDelete={(row) => void save(row.record_key, {}, true, row.revision)}
        />
      ) : null}

      <div className={mode === "editor" ? "space-y-4" : "hidden"}>
        {/* Right Column: Active Profile Editor Form */}
        {mode === "editor" && draft && selected ? (
          <ProfileForm
            draft={draft}
            selected={selected}
            rows={rows}
            dirty={dirty}
            busy={busy}
            fieldsDisabled={busy || loadFailed || Boolean(conflict)}
            activeTab={activeTab}
            setActiveTab={setActiveTab}
            pendingDelete={pendingDelete}
            setPendingDelete={setPendingDelete}
            update={update}
            onSave={() => void save(selected, draft)}
            onDelete={() => void save(selected, {}, true)}
            onDiscard={() => {
              const row = rows.find(
                (r) => r.record_key === selected && !r.deleted,
              );
              // A profile that was never saved has nothing to revert to.
              if (!row?.payload) {
                router.push("/dashboard/profiles");
                return;
              }
              setDraft(structuredClone(row.payload));
              setDirty(false);
            }}
          />
        ) : mode === "editor" ? (
          <Deck className="flex min-h-[240px] flex-col items-center justify-center p-8 text-center">
            <h3 className="text-base font-semibold text-ink">
              This profile isn’t available
            </h3>
            <p className="mt-1 max-w-sm text-sm leading-relaxed text-ink-tertiary">
              It may have been deleted or discarded. Head back to your profiles
              to pick another or create a new one.
            </p>
            <Link
              href="/dashboard/profiles"
              className="mt-5 inline-flex h-9 items-center justify-center gap-2 rounded-full border border-hairline-strong bg-white/[0.04] px-3.5 text-sm font-medium text-ink transition-[background-color,transform] duration-150 hover:bg-white/[0.07] active:scale-[0.97]"
            >
              <ArrowLeft aria-hidden="true" className="size-4" /> Back to
              profiles
            </Link>
          </Deck>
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
