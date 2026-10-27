import { Trash2 } from "lucide-react";
import { Button, DECK, DeckHeader } from "@/components/console/kit";
import { cn } from "@/lib/utils";
import type { SyncPayload, SyncRecord } from "@/lib/basic-sync";
import {
  ProfileGeneralFields,
  ProfileStyleFields,
  ProfileContextFields,
} from "./profile-fields";

type Props = {
  draft: SyncPayload;
  selected: string;
  rows: SyncRecord[];
  dirty: boolean;
  busy: boolean;
  fieldsDisabled: boolean;
  activeTab: string;
  setActiveTab: (tab: string) => void;
  pendingDelete: boolean;
  setPendingDelete: (pending: boolean) => void;
  update: (key: string, value: unknown) => void;
  onSave: () => void;
  onDiscard: () => void;
  onDelete: () => void;
};

export function ProfileForm({
  draft,
  selected,
  rows,
  dirty,
  busy,
  fieldsDisabled,
  activeTab,
  setActiveTab,
  pendingDelete,
  setPendingDelete,
  update,
  onSave,
  onDiscard,
  onDelete,
}: Props) {
  return (
    <form
      className={cn(DECK, "flex h-full min-h-[380px] flex-col overflow-hidden")}
      onSubmit={(e) => {
        e.preventDefault();
        onSave();
      }}
    >
      <ProfileFormHeader
        draft={draft}
        dirty={dirty}
        busy={busy}
        onDiscard={onDiscard}
      />

      <fieldset
        disabled={fieldsDisabled}
        className="flex-1 space-y-6 p-5 disabled:opacity-60"
      >
        <ProfileGeneralFields draft={draft} update={update} />

        <ProfileStyleFields draft={draft} update={update} />

        <ProfileContextFields
          draft={draft}
          update={update}
          activeTab={activeTab}
          setActiveTab={setActiveTab}
        />

        {/* ── Danger Zone: Delete Profile ─────────────────────────── */}
        {rows.some((r) => r.record_key === selected && !r.deleted) ? (
          <div className="border-t border-hairline-subtle pt-4">
            {pendingDelete ? (
              <div className="flex flex-col gap-3 rounded-xl border border-danger/30 bg-danger/[0.04] p-3.5 sm:flex-row sm:items-center sm:justify-between">
                <div>
                  <p className="text-xs font-semibold text-danger">
                    Delete this profile?
                  </p>
                  <p className="mt-0.5 text-[11.5px] text-ink-tertiary">
                    This deletes saved cloud text across all your synced desktop
                    apps.
                  </p>
                </div>
                <div className="flex items-center gap-2">
                  <Button
                    type="button"
                    tone="danger"
                    disabled={busy}
                    onClick={onDelete}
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
          </div>
        ) : null}
      </fieldset>
    </form>
  );
}

function ProfileFormHeader({
  draft,
  dirty,
  busy,
  onDiscard,
}: Pick<Props, "draft" | "dirty" | "busy" | "onDiscard">) {
  return (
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
              onDiscard();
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
  );
}
