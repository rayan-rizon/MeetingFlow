import { Deck, DeckHeader } from "@/components/console/kit";
import { SYNC_SETTING_DEFAULTS, type SyncRecord } from "@/lib/basic-sync";
import { SettingCard } from "./profile-setting-card";

export function SharedPreferences({ rows, allowedModels, dirtyPreferences, disabled, onSave, onDirty }: {
  rows: SyncRecord[];
  allowedModels: string[];
  dirtyPreferences: string[];
  disabled: boolean;
  onSave: (name: string, value: unknown) => void;
  onDirty: (name: string, dirty: boolean) => void;
}) {
  return (
    <section id="shared-preferences" className="scroll-mt-24">
      <Deck className="overflow-hidden">
        <DeckHeader title="Shared preferences" label="Cross-device settings"
          note="Choose the answer model and speech language used by your desktop apps.">
          <span className="text-xs text-ink-tertiary">
            {disabled ? "Preferences unavailable" : dirtyPreferences.length > 0
              ? `Unsaved preferences (${dirtyPreferences.length})` : "Preferences synced"}
          </span>
        </DeckHeader>
        <div className="grid gap-4 p-5 sm:grid-cols-2">
          {Object.entries(SYNC_SETTING_DEFAULTS).map(([name, fallback]) => {
            const record = rows.find(row => row.record_key === `setting:${name}` && !row.deleted);
            return (
              <SettingCard key={`${name}:${record?.revision ?? 0}`} name={name}
                value={record?.payload.value ?? fallback} allowedModels={allowedModels}
                disabled={disabled} onSave={value => onSave(name, value)}
                onDirty={dirty => onDirty(name, dirty)} />
            );
          })}
        </div>
      </Deck>
    </section>
  );
}
