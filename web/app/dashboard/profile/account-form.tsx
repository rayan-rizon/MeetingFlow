"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import {
  AlertCircle,
  Check,
  KeyRound,
  Loader2,
  LogOut,
  Mail,
  ShieldCheck,
  Trash2,
  UserRound,
} from "lucide-react";
import { Field, Panel, SectionHeader, fieldClass } from "@/components/ui/primitives";
import { createClient } from "@/lib/supabase/client";

type Notice = { tone: "ok" | "danger"; text: string } | null;

export function AccountForm({
  initialName,
  email,
  emailVerified,
  initials,
}: {
  initialName: string;
  email: string;
  emailVerified: boolean;
  initials: string;
}) {
  const router = useRouter();
  const [name, setName] = useState(initialName);
  const [saving, setSaving] = useState(false);
  const [notice, setNotice] = useState<Notice>(null);
  const [resetting, setResetting] = useState(false);
  const [resetNotice, setResetNotice] = useState<Notice>(null);
  const [confirmText, setConfirmText] = useState("");
  const [deleting, setDeleting] = useState(false);
  const [deleteNotice, setDeleteNotice] = useState<Notice>(null);

  const dirty = name.trim() !== initialName.trim();

  async function saveProfile() {
    setSaving(true);
    setNotice(null);
    const supabase = createClient();
    const { error } = await supabase.auth.updateUser({
      data: { full_name: name.trim() },
    });
    setSaving(false);

    if (error) {
      setNotice({ tone: "danger", text: error.message });
      return;
    }
    setNotice({ tone: "ok", text: "Saved." });
    router.refresh();
  }

  async function sendReset() {
    setResetting(true);
    setResetNotice(null);
    const supabase = createClient();
    const { error } = await supabase.auth.resetPasswordForEmail(email, {
      redirectTo: `${window.location.origin}/reset-password`,
    });
    setResetting(false);
    setResetNotice(
      error
        ? { tone: "danger", text: "Could not send the reset email. Try again." }
        : { tone: "ok", text: `Reset link sent to ${email}.` },
    );
  }

  /**
   * Deleting an auth user needs the service role, so this posts to a route
   * handler rather than calling Supabase from the browser. The typed
   * confirmation is required because the action is irreversible.
   */
  async function deleteAccount() {
    setDeleting(true);
    setDeleteNotice(null);
    try {
      const response = await fetch("/api/account/delete", { method: "POST" });
      const payload = (await response.json()) as { error?: string };
      if (!response.ok) {
        throw new Error(payload.error ?? "Could not delete the account.");
      }
      const supabase = createClient();
      await supabase.auth.signOut();
      router.push("/");
      router.refresh();
    } catch (caught) {
      setDeleting(false);
      setDeleteNotice({
        tone: "danger",
        text:
          caught instanceof Error
            ? caught.message
            : "Could not delete the account.",
      });
    }
  }

  async function signOut() {
    const supabase = createClient();
    await supabase.auth.signOut();
    router.push("/");
    router.refresh();
  }

  return (
    <div className="space-y-5">
      {/* ── Identity ──────────────────────────────────────────────────────── */}
      <Panel className="p-5">
        <SectionHeader eyebrow="Profile" title="Your details" />

        <div className="mt-5 flex flex-col gap-5 sm:flex-row sm:items-start">
          <div className="flex flex-col items-center gap-3">
            <span
              aria-hidden="true"
              className="flex size-20 items-center justify-center rounded-2xl bg-brand-400 font-mono text-2xl font-bold text-brand-fg shadow-glow-brand"
            >
              {initials}
            </span>
          </div>

          <div className="flex-1 space-y-5">
            <Field label="Display name" htmlFor="full_name">
              <div className="relative">
                <UserRound className="pointer-events-none absolute left-4 top-1/2 size-4 -translate-y-1/2 text-ink-faint" />
                <input
                  id="full_name"
                  value={name}
                  onChange={(event) => setName(event.target.value)}
                  placeholder="Your name"
                  className={`${fieldClass} pl-11`}
                />
              </div>
            </Field>

            <Field
              label="Email"
              htmlFor="email"
              hint="Contact support to change the address on the account."
            >
              <div className="relative">
                <Mail className="pointer-events-none absolute left-4 top-1/2 size-4 -translate-y-1/2 text-ink-faint" />
                <input
                  id="email"
                  value={email}
                  readOnly
                  className={`${fieldClass} cursor-not-allowed pl-11 pr-11 text-ink-tertiary`}
                />
                {emailVerified ? (
                  <ShieldCheck
                    aria-label="Verified"
                    className="absolute right-4 top-1/2 size-4 -translate-y-1/2 text-ok"
                  />
                ) : null}
              </div>
            </Field>

            <div className="flex items-center gap-3">
              <button
                type="button"
                onClick={saveProfile}
                disabled={saving || !dirty}
                className="inline-flex h-10 items-center gap-2 rounded-xl bg-brand-400 px-5 text-[13px] font-bold text-brand-fg transition-colors hover:bg-brand-300 disabled:opacity-45"
              >
                {saving ? <Loader2 className="size-4 animate-spin" /> : null}
                Save changes
              </button>
              {notice ? (
                <p
                  role="status"
                  className={`flex items-center gap-1.5 text-[13px] ${
                    notice.tone === "ok" ? "text-ok" : "text-danger"
                  }`}
                >
                  {notice.tone === "ok" ? (
                    <Check className="size-3.5" />
                  ) : (
                    <AlertCircle className="size-3.5" />
                  )}
                  {notice.text}
                </p>
              ) : null}
            </div>
          </div>
        </div>
      </Panel>

      {/* ── Security ──────────────────────────────────────────────────────── */}
      <Panel className="p-5">
        <SectionHeader
          eyebrow="Security"
          title="Password"
          description="We email a one-time link rather than asking for your current password here."
        />
        <div className="mt-5 flex flex-wrap items-center gap-3">
          <button
            type="button"
            onClick={sendReset}
            disabled={resetting}
            className="inline-flex h-10 items-center gap-2 rounded-xl border border-hairline bg-white/[0.04] px-5 text-[13px] font-semibold text-ink transition-colors hover:bg-white/[0.08] disabled:opacity-60"
          >
            {resetting ? (
              <Loader2 className="size-4 animate-spin" />
            ) : (
              <KeyRound className="size-4" />
            )}
            Send reset link
          </button>
          {resetNotice ? (
            <p
              role="status"
              className={`text-[13px] ${
                resetNotice.tone === "ok" ? "text-ok" : "text-danger"
              }`}
            >
              {resetNotice.text}
            </p>
          ) : null}
        </div>
      </Panel>

      {/* ── Session ───────────────────────────────────────────────────────── */}
      <Panel className="flex flex-col gap-4 p-5 sm:flex-row sm:items-center sm:justify-between">
        <div>
          <p className="text-[13px] font-semibold text-ink">Sign out</p>
          <p className="mt-1 text-[13px] text-ink-tertiary">
            Ends this browser session. The desktop app stays signed in.
          </p>
        </div>
        <button
          type="button"
          onClick={signOut}
          className="inline-flex h-10 shrink-0 items-center gap-2 rounded-xl border border-hairline bg-white/[0.04] px-5 text-[13px] font-semibold text-ink transition-colors hover:bg-white/[0.08]"
        >
          <LogOut className="size-4" />
          Sign out
        </button>
      </Panel>

      {/* ── Danger zone ───────────────────────────────────────────────────── */}
      <div className="rounded-2xl border border-danger/20 bg-danger/[0.03] p-5">
        <p className="mf-eyebrow text-danger/80">Danger zone</p>
        <h3 className="mt-2 font-display text-lg font-bold text-ink">
          Delete this account
        </h3>
        <p className="mt-1.5 max-w-xl text-[13px] leading-relaxed text-ink-tertiary">
          Permanently removes your profile, context profile, session history and
          usage records. Any active subscription must be cancelled separately in
          the Stripe portal. This cannot be undone.
        </p>

        <div className="mt-5 flex flex-col gap-3 sm:flex-row sm:items-end">
          <div className="w-full max-w-xs">
            <Field
              label="Type DELETE to confirm"
              htmlFor="confirm_delete"
            >
              <input
                id="confirm_delete"
                value={confirmText}
                onChange={(event) => setConfirmText(event.target.value)}
                placeholder="DELETE"
                autoComplete="off"
                className={fieldClass}
              />
            </Field>
          </div>
          <button
            type="button"
            onClick={deleteAccount}
            disabled={confirmText !== "DELETE" || deleting}
            className="inline-flex h-11 shrink-0 items-center gap-2 rounded-xl border border-danger/30 bg-danger-dim px-5 text-[13px] font-bold text-danger transition-colors hover:bg-danger/20 disabled:opacity-40"
          >
            {deleting ? (
              <Loader2 className="size-4 animate-spin" />
            ) : (
              <Trash2 className="size-4" />
            )}
            Delete account
          </button>
        </div>

        {deleteNotice ? (
          <p role="alert" className="mt-3 text-[13px] text-danger">
            {deleteNotice.text}
          </p>
        ) : null}
      </div>
    </div>
  );
}
