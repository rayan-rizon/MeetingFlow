import {
  AlertCircle,
  CheckCircle2,
  Cloud,
  Globe,
  RefreshCw,
} from "lucide-react";
import { Button, Chip, Deck } from "@/components/console/kit";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import { cn } from "@/lib/utils";

type Props = {
  dirty: boolean;
  syncState: "idle" | "syncing" | "synced" | "error";
  syncFeedback: { text: string; type: "warn" | "error" } | null;
  lastSyncedAt: Date | null;
  refreshDisabled: boolean;
  onRefresh: () => void;
  onDismiss: () => void;
};

function formatSyncTime(date: Date): string {
  return date.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });
}

export function ProfileSyncOverview({
  dirty,
  syncState,
  syncFeedback,
  lastSyncedAt,
  refreshDisabled,
  onRefresh,
  onDismiss,
}: Props) {
  return (
    <Deck className="overflow-hidden">
      <div className="flex flex-col gap-3 p-4 sm:flex-row sm:items-center sm:justify-between">
        <div className="flex items-center gap-3">
          <span className="flex size-9 shrink-0 items-center justify-center rounded-xl border border-brand-400/20 bg-brand-400/10 text-brand-300 shadow-[inset_0_1px_0_0_rgba(255,255,255,0.15)]">
            <Cloud className="size-4.5" aria-hidden="true" />
          </span>
          <div>
            <div className="flex items-center gap-2">
              <span className="text-sm font-semibold text-ink">Cloud sync</span>
              <SyncStatus dirty={dirty} syncState={syncState} syncFeedback={syncFeedback} />
            </div>
            <p className="mt-0.5 flex flex-wrap items-center gap-x-2 text-xs text-ink-secondary">
              <span>
                Saved profiles and preferences sync with your desktop apps.
                Refresh to load the latest cloud copy.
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
                onClick={onDismiss}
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
            disabled={refreshDisabled}
            onClick={onRefresh}
            className={cn(
              "h-8 min-w-[88px] justify-center rounded-full text-xs font-medium transition-[background-color,border-color,color,box-shadow,transform] duration-200 ease-out active:scale-[0.97]",
              syncState === "synced" &&
                "border-ok/40 bg-ok/[0.08] text-ok shadow-[0_0_12px_rgba(52,211,153,0.12)]",
              syncState === "error" &&
                "border-danger/40 bg-danger/[0.08] text-danger shadow-[0_0_12px_rgba(244,63,94,0.12)]",
            )}
          >
            <RefreshContent syncState={syncState} />
          </Button>
        </div>
      </div>
    </Deck>
  );
}

function SyncStatus({ dirty, syncState, syncFeedback }: Pick<Props, "dirty" | "syncState" | "syncFeedback">) {
  return (
dirty ? (
                <Chip tone="warn">Unsaved changes</Chip>
              ) : syncState === "syncing" ? (
                <Chip tone="brand">
                  <span className="inline-block size-1.5 animate-pulse rounded-full bg-brand-400" />
                  Syncing…
                </Chip>
              ) : syncState === "error" || syncFeedback?.type === "error" ? (
                <Chip tone="warn">Sync unavailable</Chip>
              ) : (
                <Chip tone="ok">
                  <span className="inline-block size-1.5 rounded-full bg-ok" />
                  Cloud copy loaded
                </Chip>
              )
  );
}

function RefreshContent({ syncState }: { syncState: Props["syncState"] }) {
  return (
    <>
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
          <CheckCircle2 className="size-3.5 text-ok" aria-hidden="true" />
          <span>Synced</span>
        </>
      ) : syncState === "error" ? (
        <>
          <AlertCircle className="size-3.5 text-danger" aria-hidden="true" />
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
    </>
  );
}
