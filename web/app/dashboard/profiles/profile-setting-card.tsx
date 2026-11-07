import { useState } from "react";
import { Bot, Languages } from "lucide-react";
import { Button } from "@/components/console/kit";
import { cn } from "@/lib/utils";
import { languageOptions } from "@/lib/types";
import { answerModelChoices } from "@/lib/answer-models";
import { ProfileSelect } from "./profile-select";
import { inputClass } from "./profile-fields";

const meta = {
  selectedModel: {
    label: "Answer model",
    desc: "The model used for AI answers. GPT-6 Luna is recommended; availability follows your plan.",
    icon: Bot,
  },
  onboardingMeetingAudioLanguage: {
    label: "Meeting speech language",
    desc: "The language spoken in your meetings. Set the answer language separately in each profile.",
    icon: Languages,
  },
};

export function SettingCard({
  name, value, allowedModels, disabled, onSave, onDirty,
}: {
  name: string;
  value: unknown;
  allowedModels: string[];
  disabled: boolean;
  onSave: (val: unknown) => void;
  onDirty: (isDirty: boolean) => void;
}) {
  const [draft, setDraft] = useState(String(value));
  const isDirty = draft !== String(value);
  const currentMeta = meta[name as keyof typeof meta];
  const Icon = currentMeta.icon;
  const choices = name === "selectedModel"
    ? answerModelChoices(allowedModels, String(value))
    : [...new Set(["Auto-detect", ...languageOptions.map(opt => opt.label), String(value)])]
        .map(label => ({ value: label, label, disabled: false }));

  function updateValue(next: string) {
    setDraft(next);
    onDirty(next !== String(value));
  }

  return (
    <div className={cn(
      "flex flex-col justify-between rounded-xl border p-4 transition-colors",
      isDirty ? "border-brand-400/40 bg-brand-500/[0.02]" : "border-hairline bg-white/[0.015]",
    )}>
      <div>
        <div className="flex items-center gap-2">
          <span className="flex size-7 shrink-0 items-center justify-center rounded-lg border border-white/10 bg-white/[0.04] text-brand-300">
            <Icon className="size-3.5" aria-hidden="true" />
          </span>
          <span className="text-xs font-semibold text-ink">{currentMeta.label}</span>
        </div>
        <p className="mt-1 text-[11.5px] leading-relaxed text-ink-tertiary">{currentMeta.desc}</p>
      </div>
      <div className="mt-4 space-y-2">
        <ProfileSelect aria-label={currentMeta.label} className={inputClass}
          disabled={disabled} value={draft} onValueChange={updateValue}>
          {choices.map(choice => (
            <option key={choice.value} value={choice.value} disabled={choice.disabled}>
              {choice.label}
            </option>
          ))}
        </ProfileSelect>
        {isDirty ? (
          <div className="flex items-center gap-2">
            <Button tone="brand" disabled={disabled} onClick={() => onSave(draft)} className="h-7 text-xs">Save</Button>
            <Button tone="outline" disabled={disabled} onClick={() => updateValue(String(value))} className="h-7 text-xs">Discard</Button>
          </div>
        ) : null}
      </div>
    </div>
  );
}
