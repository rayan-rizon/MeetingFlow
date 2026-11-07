import type { SyncPayload } from "@/lib/basic-sync";
import { ProfileSelect } from "./profile-select";

const fields = [
  { key: "format", label: "Answer format", fallback: "Full answer", options: [
    ["Full answer", "Full answer"], ["Talking points", "Key points"],
  ] },
  { key: "delivery", label: "Answer delivery", fallback: "Follow tone", options: [
    ["Follow tone", "Follow selected tone"], ["Conversational", "Natural tone"],
    ["Polished", "Polished"],
  ] },
  { key: "contextScope", label: "Conversation context", fallback: "Conversation", options: [
    ["Conversation", "Remember this conversation"], ["Current question", "Current question only"],
  ] },
  { key: "missingDetails", label: "Missing personal details", fallback: "Editable cues", options: [
    ["Editable cues", "Leave fill-in prompts"], ["Ask me first", "Ask me first"],
  ] },
];

export function ProfileAnswerPreferences({ draft, update, inputClassName }: {
  draft: SyncPayload;
  inputClassName: string;
  update: (key: string, value: unknown) => void;
}) {
  const saved = draft.answerPreferences as Record<string, string> | undefined;
  const preferences = Object.fromEntries(fields.map(field => [field.key, saved?.[field.key] ?? field.fallback]));
  return (
    <div className="grid gap-3 sm:grid-cols-2">
      {fields.map(field => (
        <div key={field.key} className="space-y-1">
          <label className="text-xs font-medium text-ink-secondary">{field.label}</label>
          <ProfileSelect aria-label={field.label} className={inputClassName}
            value={preferences[field.key]}
            onValueChange={value => update("answerPreferences", { ...preferences, [field.key]: value })}>
            {field.options.filter(([value]) => value !== "Polished" || preferences[field.key] === "Polished").map(([value, label]) => <option key={value} value={value}>{label}</option>)}
          </ProfileSelect>
        </div>
      ))}
      <p className="text-xs text-ink-tertiary sm:col-span-2">
        Your profile and screen remain available with current-question context. Fill-in prompts leave missing personal facts for you to complete.
      </p>
    </div>
  );
}
