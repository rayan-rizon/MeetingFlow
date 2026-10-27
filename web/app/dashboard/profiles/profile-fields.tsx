import { Briefcase, SlidersHorizontal, FileText } from "lucide-react";
import { FIELD, NUM } from "@/components/console/kit";
import { cn } from "@/lib/utils";
import { languageOptions } from "@/lib/types";
import {
  LENGTHS,
  MEETING_TYPES,
  TONES,
  type SyncPayload,
} from "@/lib/basic-sync";
import { ProfileSelect } from "./profile-select";

type FieldProps = {
  draft: SyncPayload;
  update: (key: string, value: unknown) => void;
};

export const inputClass = cn(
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

export function ProfileGeneralFields({ draft, update }: FieldProps) {
  return (
    <div className="space-y-3.5">
      <h3 className="flex items-center gap-2 text-[12.5px] font-semibold text-ink-secondary uppercase tracking-wider font-mono">
        <Briefcase className="size-3.5 text-brand-300" />
        Target & Basic Setup
      </h3>

      <div className="grid gap-3 sm:grid-cols-2">
        {textFields
          .filter(
            ({ key }) =>
              key === "profileName" || draft.meetingType === "Interview",
          )
          .map(({ key, label, placeholder, required }) => (
            <div key={key} className="space-y-1">
              <label className="text-xs font-medium text-ink-secondary">
                {label}{" "}
                {required ? <span className="text-brand-300">*</span> : null}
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
            onValueChange={(value) => update("interviewLanguage", value)}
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
  );
}

export function ProfileStyleFields({ draft, update }: FieldProps) {
  return (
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
          Client calls use plain, clear prose. Bullet points and concise
          formatting are applied automatically.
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
              onChange={(e) => update("useBulletPoints", e.target.checked)}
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
              onChange={(e) => update("simpleLanguage", e.target.checked)}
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
  );
}

export function ProfileContextFields({
  draft,
  update,
  activeTab,
  setActiveTab,
}: FieldProps & { activeTab: string; setActiveTab: (tab: string) => void }) {
  return (
    <div className="space-y-3 border-t border-hairline-subtle pt-4">
      <div className="flex items-center justify-between">
        <h3 className="flex items-center gap-2 text-[12.5px] font-semibold text-ink-secondary uppercase tracking-wider font-mono">
          <FileText className="size-3.5 text-brand-300" />
          Context Materials
        </h3>
      </div>

      <ContextTabs
        draft={draft}
        activeTab={activeTab}
        setActiveTab={setActiveTab}
      />

      {draft.meetingType === "Interview" ? (
        <InterviewContext draft={draft} update={update} activeTab={activeTab} />
      ) : (
        <MeetingContext draft={draft} update={update} activeTab={activeTab} />
      )}
    </div>
  );
}

type ContextProps = FieldProps & { activeTab: string };

function ContextTabs({
  draft,
  activeTab,
  setActiveTab,
}: {
  draft: SyncPayload;
  activeTab: string;
  setActiveTab: (tab: string) => void;
}) {
  return (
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
  );
}

function InterviewContext({ draft, update, activeTab }: ContextProps) {
  return (
    <>
      {activeTab === "resume" ? (
        <div className="space-y-1.5">
          <div className="flex items-center justify-between text-xs text-ink-secondary">
            <span>Paste your resume, projects, or background summary:</span>
            <span className={cn(NUM, "text-[11px] text-ink-tertiary")}>
              {String(draft.resumeText ?? "").length.toLocaleString()} / 180,000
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
            <span>Paste target job posting or specifications:</span>
            <span className={cn(NUM, "text-[11px] text-ink-tertiary")}>
              {String(draft.jobDescription ?? "").length.toLocaleString()} /
              180,000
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
            onChange={(e) => update("jobDescription", e.target.value)}
          />
        </div>
      ) : null}

      {activeTab === "instructions" ? (
        <div className="space-y-1.5">
          <div className="flex items-center justify-between text-xs text-ink-secondary">
            <span>Custom instructions / special notes:</span>
            <span className={cn(NUM, "text-[11px] text-ink-tertiary")}>
              {String(draft.extraContext ?? "").length.toLocaleString()} /
              180,000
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
            onChange={(e) => update("extraContext", e.target.value)}
          />
        </div>
      ) : null}
    </>
  );
}

function MeetingContext({ draft, update, activeTab }: ContextProps) {
  return (
    <>
      {["goal", "agenda", "reference", "boundaries"].includes(activeTab) ? (
        <div className="space-y-1.5">
          <div className="flex items-center justify-between text-xs text-ink-secondary capitalize">
            <span>{activeTab} details:</span>
            <span className={cn(NUM, "text-[11px] text-ink-tertiary")}>
              {String(
                (draft.meetingContext as Record<string, string> | null)?.[
                  activeTab
                ] ?? "",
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
              (draft.meetingContext as Record<string, string> | null)?.[
                activeTab
              ] ?? "",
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
            <span className={cn(NUM, "text-[11px] text-ink-tertiary")}>
              {String(draft.extraContext ?? "").length.toLocaleString()} /
              180,000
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
            onChange={(e) => update("extraContext", e.target.value)}
          />
        </div>
      )}
    </>
  );
}
