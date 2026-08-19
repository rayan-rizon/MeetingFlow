"use client";

import { useActionState, useMemo } from "react";
import { useFormStatus } from "react-dom";
import { Briefcase, FileText, Globe, MessagesSquare, Save } from "lucide-react";
import {
  Button,
  Deck,
  DeckHeader,
  FIELD,
  Field,
  MICRO,
  MUTED,
  NUM,
  Notice,
} from "@/components/console/kit";
import { cn } from "@/lib/utils";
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
    <form action={formAction} className="space-y-4">
      {/* Completeness banner */}
      <Deck className="flex flex-col gap-3 px-4 py-3 sm:flex-row sm:items-center sm:justify-between">
        <div className="min-w-0">
          <p className={cn(MICRO, MUTED)}>Profile completeness</p>
          <p className="mt-1 text-[12px] text-ink-secondary">
            {completeness === 100
              ? "Every field the assistant uses is filled in."
              : "Answers get sharper as you fill in role, company, job description and resume."}
          </p>
        </div>
        <div className="flex shrink-0 items-center gap-3">
          <div className="h-1.5 w-28 overflow-hidden rounded-full bg-white/[0.07]">
            <div
              className={cn(
                "mf-grow h-full rounded-full",
                completeness === 100 ? "bg-ok" : "bg-brand-400",
              )}
              style={{ width: `${completeness}%` }}
            />
          </div>
          <span
            className={cn(
              NUM,
              "text-[15px] font-semibold",
              completeness === 100 ? "text-ok" : "text-ink",
            )}
          >
            {completeness}%
          </span>
        </div>
      </Deck>

      {/* ── Role ──────────────────────────────────────────────────────────── */}
      <Deck>
        <DeckHeader
          label="Who you are"
          title="Role and seniority"
          note="Sets the vocabulary, depth and framing the assistant uses when it drafts an answer."
        />
        <div className="grid gap-4 sm:grid-cols-2 p-4">
          <Field label="Target role" htmlFor="role">
            <div className="relative">
              <Briefcase className="pointer-events-none absolute left-3 top-1/2 size-3.5 -translate-y-1/2 text-ink-faint" />
              <input
                id="role"
                name="role"
                defaultValue={profile.role}
                placeholder="Senior Backend Engineer"
                className={cn(FIELD, "pl-9")}
              />
            </div>
          </Field>

          <Field label="Experience level" htmlFor="experience_level">
            <select
              id="experience_level"
              name="experience_level"
              defaultValue={profile.experience_level}
              className={FIELD}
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
              className={FIELD}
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
              className={FIELD}
            />
          </Field>
        </div>
      </Deck>

      {/* ── Meeting defaults ──────────────────────────────────────────────── */}
      <Deck>
        <DeckHeader
          label="Session defaults"
          title="Meeting type and language"
          note="What the desktop app starts with when you open a new session."
        />
        <div className="grid gap-4 sm:grid-cols-2 p-4">
          <Field label="Default meeting type" htmlFor="meeting_type">
            <div className="relative">
              <MessagesSquare className="pointer-events-none absolute left-3 top-1/2 size-3.5 -translate-y-1/2 text-ink-faint" />
              <select
                id="meeting_type"
                name="meeting_type"
                defaultValue={profile.meeting_type}
                className={cn(FIELD, "pl-9")}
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
              <Globe className="pointer-events-none absolute left-3 top-1/2 size-3.5 -translate-y-1/2 text-ink-faint" />
              <select
                id="interview_language"
                name="interview_language"
                defaultValue={profile.interview_language}
                className={cn(FIELD, "pl-9")}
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
      </Deck>

      {/* ── Source material ───────────────────────────────────────────────── */}
      <Deck>
        <DeckHeader
          label="Source material"
          title="What the assistant reads"
          note="Paste the real text. The assistant quotes specifics from here rather than inventing them."
        />
        <div className="space-y-4 p-4">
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
              className={cn(FIELD, "h-auto resize-y py-2 leading-relaxed")}
            />
          </Field>

          <Field
            label="Resume"
            htmlFor="resume_text"
            hint="Plain text. Bullet points are fine — structure matters more than formatting."
          >
            <div className="relative">
              <FileText className="pointer-events-none absolute right-3 top-3 size-3.5 text-ink-faint" />
              <textarea
                id="resume_text"
                name="resume_text"
                rows={10}
                defaultValue={profile.resume_text}
                placeholder="Paste your resume…"
                className={cn(FIELD, NUM, "h-auto resize-y py-2 pr-9 leading-relaxed")}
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
              className={cn(FIELD, "h-auto resize-y py-2 leading-relaxed")}
            />
          </Field>
        </div>
      </Deck>

      {/* ── Save bar ──────────────────────────────────────────────────────── */}
      <div className="sticky bottom-4 z-10">
        <div className="flex flex-col gap-3 rounded-xl border border-hairline bg-surface-overlay/90 px-3 py-2.5 shadow-pop backdrop-blur-xl sm:flex-row sm:items-center sm:justify-between">
          <div role="status" aria-live="polite" className="flex min-h-5 items-center px-1">
            {state.status === "success" ? (
              <Notice status="success">{state.message}</Notice>
            ) : state.status === "error" ? (
              <Notice status="error">{state.message}</Notice>
            ) : (
              <span className={cn(MICRO, MUTED, "normal-case tracking-[0.04em]")}>
                Changes apply to your next session.
              </span>
            )}
          </div>
          <SubmitButton />
        </div>
      </div>
    </form>
  );
}

function SubmitButton() {
  const { pending } = useFormStatus();

  return (
    <Button type="submit" disabled={pending} loading={pending} className="shrink-0">
      {pending ? null : <Save aria-hidden="true" className="size-3.5" />}
      {pending ? "Saving…" : "Save profile"}
    </Button>
  );
}
