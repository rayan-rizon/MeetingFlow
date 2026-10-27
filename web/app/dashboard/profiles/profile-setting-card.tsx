import { useState, type ComponentType } from "react";
import { Bot, Languages, Sparkles, Zap } from "lucide-react";
import { Button } from "@/components/console/kit";
import { cn } from "@/lib/utils";
import { languageOptions } from "@/lib/types";
import { ProfileSelect } from "./profile-select";
import { inputClass } from "./profile-fields";

const meta: Record<
  string,
  {
    label: string;
    desc: string;
    icon: ComponentType<{ className?: string }>;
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

export function SettingCard({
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

      <SettingControl
        name={name}
        value={value}
        draft={draft}
        disabled={disabled}
        label={currentMeta.label}
        choices={choices}
        isDirty={isDirty}
        updateValue={updateValue}
        onSave={onSave}
      />
    </div>
  );
}

function SettingActions({
  isDirty,
  disabled,
  onSave,
  onDiscard,
}: {
  isDirty: boolean;
  disabled: boolean;
  onSave: () => void;
  onDiscard: () => void;
}) {
  if (!isDirty) return null;
  return (
    <div className="flex items-center gap-2">
      <Button
        tone="brand"
        disabled={disabled}
        onClick={onSave}
        className="h-7 text-xs"
      >
        Save
      </Button>
      <Button
        tone="outline"
        disabled={disabled}
        onClick={onDiscard}
        className="h-7 text-xs"
      >
        Discard
      </Button>
    </div>
  );
}

function SettingControl({
  name,
  value,
  draft,
  disabled,
  label,
  choices,
  isDirty,
  updateValue,
  onSave,
}: {
  name: string;
  value: unknown;
  draft: unknown;
  disabled: boolean;
  label: string;
  choices: string[];
  isDirty: boolean;
  updateValue: (value: unknown) => void;
  onSave: (value: unknown) => void;
}) {
  return (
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
            aria-label={label}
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
          <SettingActions
            isDirty={isDirty}
            disabled={disabled}
            onSave={() => onSave(draft)}
            onDiscard={() => updateValue(value)}
          />
        </div>
      ) : choices.length ? (
        <div className="space-y-2">
          <ProfileSelect
            aria-label={label}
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
          <SettingActions
            isDirty={isDirty}
            disabled={disabled}
            onSave={() => onSave(draft)}
            onDiscard={() => updateValue(value)}
          />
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
          <SettingActions
            isDirty={isDirty}
            disabled={disabled}
            onSave={() => onSave(draft)}
            onDiscard={() => updateValue(value)}
          />
        </div>
      )}
    </div>
  );
}
