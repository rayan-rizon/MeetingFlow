"use client";

import { useState } from "react";
import type { SetupProfile } from "@/lib/types";
import { languageOptions, meetingTypes } from "@/lib/types";

export function SetupForm({
  initialProfile
}: {
  initialProfile: SetupProfile;
}) {
  const [profile, setProfile] = useState<SetupProfile>(initialProfile);
  const [status, setStatus] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);

  function update<K extends keyof SetupProfile>(key: K, value: SetupProfile[K]) {
    setProfile((current) => ({
      ...current,
      [key]: value
    }));
  }

  async function saveProfile() {
    setSaving(true);
    setStatus(null);
    setError(null);

    try {
      const response = await fetch("/api/setup-profile", {
        method: "PUT",
        headers: {
          "Content-Type": "application/json"
        },
        body: JSON.stringify(profile)
      });

      const payload = (await response.json()) as { error?: string };
      if (!response.ok) {
        throw new Error(payload.error ?? "Failed to save profile.");
      }

      setStatus("Setup profile saved.");
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Failed to save profile.");
    } finally {
      setSaving(false);
    }
  }

  return (
    <div className="rounded-[2rem] border border-white/10 bg-white/[0.04] p-6 shadow-panel">
      <div className="grid gap-6 md:grid-cols-2">
        <label className="block">
          <span className="mb-2 block text-sm font-medium text-slate-200">
            Role
          </span>
          <input
            value={profile.role}
            onChange={(event) => update("role", event.target.value)}
            className="w-full rounded-2xl border border-white/10 bg-slate-950/40 px-4 py-3 text-sm text-white outline-none transition focus:border-ember-300/50"
          />
        </label>

        <label className="block">
          <span className="mb-2 block text-sm font-medium text-slate-200">
            Experience level
          </span>
          <input
            value={profile.experience_level}
            onChange={(event) => update("experience_level", event.target.value)}
            className="w-full rounded-2xl border border-white/10 bg-slate-950/40 px-4 py-3 text-sm text-white outline-none transition focus:border-ember-300/50"
          />
        </label>

        <label className="block">
          <span className="mb-2 block text-sm font-medium text-slate-200">
            Company name
          </span>
          <input
            value={profile.company_name}
            onChange={(event) => update("company_name", event.target.value)}
            className="w-full rounded-2xl border border-white/10 bg-slate-950/40 px-4 py-3 text-sm text-white outline-none transition focus:border-ember-300/50"
          />
        </label>

        <label className="block">
          <span className="mb-2 block text-sm font-medium text-slate-200">
            Job post URL
          </span>
          <input
            value={profile.job_post_url}
            onChange={(event) => update("job_post_url", event.target.value)}
            className="w-full rounded-2xl border border-white/10 bg-slate-950/40 px-4 py-3 text-sm text-white outline-none transition focus:border-ember-300/50"
          />
        </label>

        <label className="block">
          <span className="mb-2 block text-sm font-medium text-slate-200">
            Meeting type
          </span>
          <select
            value={profile.meeting_type}
            onChange={(event) => update("meeting_type", event.target.value)}
            className="w-full rounded-2xl border border-white/10 bg-slate-950/40 px-4 py-3 text-sm text-white outline-none transition focus:border-ember-300/50"
          >
            {meetingTypes.map((item) => (
              <option key={item} value={item}>
                {item}
              </option>
            ))}
          </select>
        </label>

        <label className="block">
          <span className="mb-2 block text-sm font-medium text-slate-200">
            Interview language
          </span>
          <select
            value={profile.interview_language}
            onChange={(event) => update("interview_language", event.target.value)}
            className="w-full rounded-2xl border border-white/10 bg-slate-950/40 px-4 py-3 text-sm text-white outline-none transition focus:border-ember-300/50"
          >
            {languageOptions.map((item) => (
              <option key={item.value} value={item.value}>
                {item.label}
              </option>
            ))}
          </select>
        </label>
      </div>

      <div className="mt-6 grid gap-6">
        <label className="block">
          <span className="mb-2 block text-sm font-medium text-slate-200">
            Job description
          </span>
          <textarea
            value={profile.job_description}
            onChange={(event) => update("job_description", event.target.value)}
            rows={5}
            className="w-full rounded-3xl border border-white/10 bg-slate-950/40 px-4 py-3 text-sm text-white outline-none transition focus:border-ember-300/50"
          />
        </label>

        <label className="block">
          <span className="mb-2 block text-sm font-medium text-slate-200">
            Resume text
          </span>
          <textarea
            value={profile.resume_text}
            onChange={(event) => update("resume_text", event.target.value)}
            rows={8}
            className="w-full rounded-3xl border border-white/10 bg-slate-950/40 px-4 py-3 text-sm text-white outline-none transition focus:border-ember-300/50"
          />
        </label>

        <label className="block">
          <span className="mb-2 block text-sm font-medium text-slate-200">
            Extra context
          </span>
          <textarea
            value={profile.extra_context}
            onChange={(event) => update("extra_context", event.target.value)}
            rows={4}
            className="w-full rounded-3xl border border-white/10 bg-slate-950/40 px-4 py-3 text-sm text-white outline-none transition focus:border-ember-300/50"
          />
        </label>
      </div>

      <div className="mt-6 flex flex-col gap-3 sm:flex-row sm:items-center">
        <button
          type="button"
          onClick={saveProfile}
          disabled={saving}
          className="rounded-full bg-ember-400 px-5 py-3 text-sm font-semibold text-slate-950 transition hover:bg-ember-300 disabled:opacity-60"
        >
          {saving ? "Saving..." : "Save setup profile"}
        </button>
        {status ? <p className="text-sm text-emerald-300">{status}</p> : null}
        {error ? <p className="text-sm text-red-300">{error}</p> : null}
      </div>
    </div>
  );
}
