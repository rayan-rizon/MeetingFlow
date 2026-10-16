"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { KeyRound, Mail, ShieldCheck, Trash2, UserRound } from "lucide-react";
import {
  Button,
  Deck,
  DeckHeader,
  FIELD,
  Field,
  NUM,
  Notice as InlineNotice,
} from "@/components/console/kit";
import { createClient } from "@/lib/supabase/client";
import { RecoveryNotice } from "@/components/app/recovery-notice";
import { readUserResponse, userFailure, UserRequestError, type UserFailure } from "@/lib/user-errors";
import { cn } from "@/lib/utils";

type Notice = { tone: "ok" | "danger"; text: string; failure?: UserFailure } | null;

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
    try {
      const { error } = await createClient().auth.updateUser({ data: { full_name: name.trim() } });
      if (error) throw error;
      setNotice({ tone: "ok", text: "Saved." });
      router.refresh();
    } catch (error) {
      const failure = userFailure("profile", error);
      setNotice({ tone: "danger", text: failure.message, failure });
    } finally { setSaving(false); }
  }

  async function sendReset() {
    setResetting(true);
    setResetNotice(null);
    try {
      const response = await fetch("/api/account/reset-password", {
        method: "POST", credentials: "same-origin", signal: AbortSignal.timeout(20_000),
      });
      await readUserResponse(response, "reset-email");
      setResetNotice({ tone: "ok", text: `Reset link sent to ${email}.` });
    } catch (caught) {
      const failure = userFailure("reset-email", caught);
      setResetNotice({ tone: "danger", text: failure.message, failure });
    } finally {
      setResetting(false);
    }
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
      const payload = await response.json().catch(() => null) as { error?: string; reauth_required?: boolean } | null;
      if (response.status === 403 && payload?.reauth_required) {
        // Deletion needs a fresh sign-in; come straight back here afterwards.
        await createClient().auth.signOut();
        router.push("/sign-in?next=/dashboard/profile&reauth=delete");
        return;
      }
      if (!response.ok) {
        throw new UserRequestError(userFailure("delete", undefined, response.status, payload?.error));
      }
      if (!payload) throw new UserRequestError(userFailure("delete"));
      const supabase = createClient();
      await supabase.auth.signOut();
      router.push("/");
      router.refresh();
    } catch (caught) {
      setDeleting(false);
      const failure = userFailure("delete", caught);
      setDeleteNotice({ tone: "danger", text: failure.message, failure });
    }
  }

  return (
    <div className="space-y-4">
      {/* ── Identity ──────────────────────────────────────────────────────── */}
      <Deck>
        <DeckHeader label="Profile" title="Your details" />

        <div className="flex flex-col gap-4 p-4 sm:flex-row sm:items-start">
          <span
            aria-hidden="true"
            className="flex size-12 shrink-0 items-center justify-center rounded-xl bg-brand-400 font-mono text-[15px] font-bold text-brand-fg shadow-glow-brand"
          >
            {initials}
          </span>

          <div className="flex-1 space-y-3">
            <Field label="Display name" htmlFor="full_name">
              <div className="relative">
                <UserRound aria-hidden="true" className="pointer-events-none absolute start-3 top-1/2 size-3.5 -translate-y-1/2 text-ink-faint" />
                <input
                  id="full_name"
                  value={name}
                  onChange={(event) => setName(event.target.value)}
                  placeholder="Your name"
                  className={cn(FIELD, "ps-9")}
                />
              </div>
            </Field>

            <Field
              label="Email"
              htmlFor="email"
              hint="Contact support to change the address on the account."
            >
              <div className="relative">
                <Mail aria-hidden="true" className="pointer-events-none absolute start-3 top-1/2 size-3.5 -translate-y-1/2 text-ink-faint" />
                <input
                  id="email"
                  value={email}
                  readOnly
                  className={cn(
                    FIELD,
                    "cursor-not-allowed ps-9 pe-9 text-ink-tertiary",
                  )}
                />
                {emailVerified ? (
                  <span
                    title="Verified"
                    className="absolute end-3 top-1/2 -translate-y-1/2 flex items-center"
                  >
                    <ShieldCheck
                      aria-label="Verified"
                      className="size-3.5 text-ok"
                    />
                  </span>
                ) : null}
              </div>
            </Field>

            <div className="flex flex-wrap items-center gap-3">
              <Button
                type="button"
                onClick={saveProfile}
                disabled={saving || !dirty}
                loading={saving}
              >
                Save changes
              </Button>
              {notice?.failure ? <RecoveryNotice failure={notice.failure} onRetry={() => { void saveProfile(); }} returnTo="/dashboard/profile" /> : notice ? (
                <InlineNotice
                  status={notice.tone === "ok" ? "success" : "error"}
                >
                  {notice.text}
                </InlineNotice>
              ) : null}
            </div>
          </div>
        </div>
      </Deck>

      {/* ── Security ──────────────────────────────────────────────────────── */}
      <Deck>
        <DeckHeader
          label="Security"
          title="Password"
          note="We email a one-time link rather than asking for your current password here."
        />
        <div className="flex flex-wrap items-center gap-3 p-4">
          <Button
            type="button"
            tone="outline"
            onClick={sendReset}
            disabled={resetting}
            loading={resetting}
          >
            {resetting ? null : (
              <KeyRound aria-hidden="true" className="size-3.5" />
            )}
            Send reset link
          </Button>
          {resetNotice?.failure ? <RecoveryNotice failure={resetNotice.failure} onRetry={() => { void sendReset(); }} returnTo="/dashboard/profile" /> : resetNotice ? (
            <InlineNotice
              status={resetNotice.tone === "ok" ? "success" : "error"}
            >
              {resetNotice.text}
            </InlineNotice>
          ) : null}
        </div>
      </Deck>

      {/* ── Danger zone ───────────────────────────────────────────────────── */}
      <Deck className="border-danger/20 bg-danger/[0.03]">
        <DeckHeader
          label="Danger zone"
          tone="danger"
          title="Delete this account"
          note="Permanently removes your server-side profile, session history and usage records. Clear locally encrypted context profiles separately in the desktop app. Any active subscription must be cancelled separately in the Stripe portal. This cannot be undone."
          className="border-danger/15"
        />
        <div className="space-y-2 p-4">
          <div className="flex flex-col gap-3 sm:flex-row sm:items-end">
            <Field
              label="Type DELETE to confirm"
              htmlFor="confirm_delete"
              className="w-full max-w-xs"
            >
              <input
                id="confirm_delete"
                value={confirmText}
                onChange={(event) => setConfirmText(event.target.value)}
                placeholder="DELETE"
                autoComplete="off"
                className={cn(FIELD, NUM)}
              />
            </Field>
            <Button
              type="button"
              tone="danger"
              onClick={deleteAccount}
              disabled={confirmText !== "DELETE" || deleting}
              loading={deleting}
              className="shrink-0"
            >
              {deleting ? null : (
                <Trash2 aria-hidden="true" className="size-3.5" />
              )}
              Delete account
            </Button>
          </div>
          {deleteNotice?.failure ? <RecoveryNotice failure={deleteNotice.failure} returnTo="/dashboard/profile" /> : deleteNotice ? (
            <InlineNotice status="error">{deleteNotice.text}</InlineNotice>
          ) : null}
        </div>
      </Deck>
    </div>
  );
}
