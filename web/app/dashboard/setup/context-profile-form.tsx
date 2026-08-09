"use client";

import { useActionState, useMemo } from "react";
import { useFormStatus } from "react-dom";
import {
  AlertCircle,
  Briefcase,
  Check,
  FileText,
  Globe,
  Loader2,
  MessagesSquare,
  Save,
} from "lucide-react";
import { Field, Panel, SectionHeader, fieldClass } from "@/components/ui/primitives";
import { saveContextProfile, type ContextProfileState } from "./actions";
import { EXPERIENCE_LEVELS, LANGUAGES, MEETING_TYPES } from "./constants";

export type ContextProfile = {
  role: string;
  experience_level: string;
  company_name: string;
  job_description: string;
  job_post_url: string;
  resume_text: string;
  extra_context: string;
  meeting_type: string;
  interview_language: string;
};

const initialState: ContextProfileState = { status: "idle", message: "" };

export function ContextProfileForm({ profile }: { profile: ContextProfile }) {
  const [state, formAction] = useActionState(saveContextProfile, initialState);

  /**
   * Completeness is the honest signal here: the assistant's answers are only
   * as good as the context behind them, so show which pieces are still blank.
   */
  const completeness = useMemo(() => {
    const checks = [
      Boolean(profile.role?.trim()),
      Boolean(profile.company_name?.trim()),
      Boolean(profile.job_description?.trim()),
      Boolean(profile.resume_text?.trim()),
    ];
    return Math.round((checks.filter(Boolean).length / checks.length) * 100);
  }, [profile]);

  return (
    <form action={formAction} className="space-y-5">
      {/* Completeness banner */}
      <Panel className="flex flex-col gap-4 p-5 sm:flex-row sm:items-center sm:justify-between">
        <div className="min-w-0">
          <p className="text-[13px] font-semibold text-ink">
            Profile completeness
          </p>
          <p className="mt-0.5 text-xs text-ink-tertiary">
            {completeness === 100
              ? "Every field the model uses is filled in."
              : "Answers get sharper as you fill in role, company, job description and resume."}
          </p>
        </div>
        <div className="flex items-center gap-3">
          <div className="h-1.5 w-32 overflow-hidden rounded-full bg-white/[0.07]">
            <div
              className="h-full rounded-full bg-brand-400 transition-[width] duration-700 ease-out-expo"
              style={{ width: `${completeness}%` }}
            />
          </div>
          <span className="tabular text-sm font-semibold text-ink">
            {completeness}%
          </span>
        </div>
      </Panel>

      {/* ── Role ──────────────────────────────────────────────────────────── */}
      <Panel className="p-5">
        <SectionHeader
          eyebrow="Who you are"
          title="Role and seniority"
          description="Sets the vocabulary, depth and framing the assistant uses when it drafts an answer."
        />
        <div className="mt-5 grid gap-5 sm:grid-cols-2">
          <Field label="Target role" htmlFor="role">
            <div className="relative">
              <Briefcase className="pointer-events-none absolute left-4 top-1/2 size-4 -translate-y-1/2 text-ink-faint" />
              <input
                id="role"
                name="role"
                defaultValue={profile.role}
                placeholder="Senior Backend Engineer"
                className={`${fieldClass} pl-11`}
              />
            </div>
          </Field>

          <Field label="Experience level" htmlFor="experience_level">
            <select
              id="experience_level"
              name="experience_level"
              defaultValue={profile.experience_level}
              className={fieldClass}
            >
              {EXPERIENCE_LEVELS.map((level) => (
                <option key={level} value={level} className="bg-surface-overlay">
                  {level}
                </option>
              ))}
            </select>
          </Field>

          <Field label="Company" htmlFor="company_name">
            <input
              id="company_name"
              name="company_name"
              defaultValue={profile.company_name}
              placeholder="Acme Corp"
              className={fieldClass}
            />
          </Field>

          <Field
            label="Job post link"
            htmlFor="job_post_url"
            hint="Optional. Used only as reference text."
          >
            <input
              id="job_post_url"
              name="job_post_url"
              type="url"
              inputMode="url"
              defaultValue={profile.job_post_url}
              placeholder="https://…"
              className={fieldClass}
            />
          </Field>
        </div>
      </Panel>

      {/* ── Meeting defaults ──────────────────────────────────────────────── */}
      <Panel className="p-5">
        <SectionHeader
          eyebrow="Session defaults"
          title="Meeting type and language"
          description="What the desktop app starts with when you open a new session."
        />
        <div className="mt-5 grid gap-5 sm:grid-cols-2">
          <Field label="Default meeting type" htmlFor="meeting_type">
            <div className="relative">
              <MessagesSquare className="pointer-events-none absolute left-4 top-1/2 size-4 -translate-y-1/2 text-ink-faint" />
              <select
                id="meeting_type"
                name="meeting_type"
                defaultValue={profile.meeting_type}
                className={`${fieldClass} pl-11`}
              >
                {MEETING_TYPES.map((type) => (
                  <option key={type} value={type} className="bg-surface-overlay">
                    {type}
                  </option>
                ))}
              </select>
            </div>
          </Field>

          <Field label="Language" htmlFor="interview_language">
            <div className="relative">
              <Globe className="pointer-events-none absolute left-4 top-1/2 size-4 -translate-y-1/2 text-ink-faint" />
              <select
                id="interview_language"
                name="interview_language"
                defaultValue={profile.interview_language}
                className={`${fieldClass} pl-11`}
              >
                {LANGUAGES.map((language) => (
                  <option
                    key={language.code}
                    value={language.code}
                    className="bg-surface-overlay"
                  >
                    {language.label}
                  </option>
                ))}
              </select>
            </div>
          </Field>
        </div>
      </Panel>

      {/* ── Source material ───────────────────────────────────────────────── */}
      <Panel className="p-5">
        <SectionHeader
          eyebrow="Source material"
          title="What the model reads"
          description="Paste the real text. The assistant quotes specifics from here rather than inventing them."
        />
        <div className="mt-5 space-y-5">
          <Field
            label="Job description"
            htmlFor="job_description"
            hint="Responsibilities and requirements from the posting."
          >
            <textarea
              id="job_description"
              name="job_description"
              rows={5}
              defaultValue={profile.job_description}
              placeholder="Paste the job description…"
              className={`${fieldClass} resize-y leading-relaxed`}
            />
          </Field>

          <Field
            label="Resume"
            htmlFor="resume_text"
            hint="Plain text. Bullet points are fine — structure matters more than formatting."
          >
            <div className="relative">
              <FileText className="pointer-events-none absolute right-4 top-4 size-4 text-ink-faint" />
              <textarea
                id="resume_text"
                name="resume_text"
                rows={10}
                defaultValue={profile.resume_text}
                placeholder="Paste your resume…"
                className={`${fieldClass} resize-y pr-11 font-mono text-[13px] leading-relaxed`}
              />
            </div>
          </Field>

          <Field
            label="Extra context"
            htmlFor="extra_context"
            hint="Anything else worth knowing — projects to emphasise, topics to avoid, tone."
          >
            <textarea
              id="extra_context"
              name="extra_context"
              rows={4}
              defaultValue={profile.extra_context}
              placeholder="Lead with the payments migration; keep answers under 90 seconds…"
              className={`${fieldClass} resize-y leading-relaxed`}
            />
          </Field>
        </div>
      </Panel>

      {/* ── Save bar ──────────────────────────────────────────────────────── */}
      <div className="sticky bottom-4 z-10">
        <div className="flex flex-col gap-3 rounded-2xl border border-hairline bg-surface-overlay/90 p-3 shadow-pop backdrop-blur-xl sm:flex-row sm:items-center sm:justify-between">
          <p
            role="status"
            aria-live="polite"
            className="flex min-h-5 items-center gap-2 px-2 text-[13px]"
          >
            {state.status === "success" ? (
              <>
                <Check className="size-4 shrink-0 text-ok" />
                <span className="text-ok">{state.message}</span>
              </>
            ) : state.status === "error" ? (
              <>
                <AlertCircle className="size-4 shrink-0 text-danger" />
                <span className="text-danger">{state.message}</span>
              </>
            ) : (
              <span className="text-ink-tertiary">
                Changes apply to your next session.
              </span>
            )}
          </p>
          <SubmitButton />
        </div>
      </div>
    </form>
  );
}

function SubmitButton() {
  const { pending } = useFormStatus();

  return (
    <button
      type="submit"
      disabled={pending}
      className="inline-flex h-10 shrink-0 items-center justify-center gap-2 rounded-xl bg-brand-400 px-5 text-[13px] font-bold text-brand-fg transition-colors hover:bg-brand-300 disabled:opacity-60"
    >
      {pending ? (
        <Loader2 className="size-4 animate-spin" />
      ) : (
        <Save className="size-4" />
      )}
      {pending ? "Saving…" : "Save profile"}
    </button>
  );
}
