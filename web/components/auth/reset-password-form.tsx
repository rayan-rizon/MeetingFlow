"use client";

import { RecoveryNotice } from "@/components/app/recovery-notice";
import { userFailure, type UserFailure } from "@/lib/user-errors";
import { useEffect, useId, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import { Check, Eye, EyeOff, Loader2, Lock } from "lucide-react";
import { createClient } from "@/lib/supabase/client";
import { cn } from "@/lib/utils";

const shell =
  "group flex h-11 items-center gap-2.5 rounded-xl border border-white/[0.08] bg-black/25 px-3.5 transition-all duration-200 focus-within:border-brand-400/70 focus-within:bg-black/40 focus-within:ring-2 focus-within:ring-brand-400/15 hover:border-white/[0.16] [html[data-theme=light]_&]:border-black/[0.1] [html[data-theme=light]_&]:bg-[#FFF7ED]/70 [html[data-theme=light]_&]:hover:border-black/[0.2] [html[data-theme=light]_&]:focus-within:bg-white";

const input =
  "w-full bg-transparent text-[13.5px] text-ink caret-brand-400 outline-none placeholder:text-ink-faint";

function PasswordField({
  id,
  label,
  value,
  onChange,
  placeholder,
}: {
  id: string;
  label: string;
  value: string;
  onChange: (next: string) => void;
  placeholder: string;
}) {
  const [visible, setVisible] = useState(false);

  return (
    <div className="space-y-1.5">
      <label htmlFor={id} className="block text-xs font-medium text-ink-secondary">
        {label}
      </label>
      <div className={shell}>
        <Lock className="size-4 shrink-0 text-ink-faint transition-colors duration-200 group-focus-within:text-brand-400" />
        <input
          id={id}
          name={id}
          type={visible ? "text" : "password"}
          value={value}
          onChange={(event) => onChange(event.target.value)}
          placeholder={placeholder}
          autoComplete="new-password"
          required
          minLength={8}
          className={input}
        />
        <button
          type="button"
          onClick={() => setVisible((v) => !v)}
          aria-label={visible ? "Hide password" : "Show password"}
          aria-pressed={visible}
          className="shrink-0 rounded-md p-1 text-ink-faint transition-colors hover:bg-white/[0.06] hover:text-ink cursor-pointer"
        >
          {visible ? <EyeOff className="size-4" /> : <Eye className="size-4" />}
        </button>
      </div>
    </div>
  );
}

export function ResetPasswordForm() {
  const router = useRouter();
  const uid = useId();

  const [password, setPassword] = useState("");
  const [confirm, setConfirm] = useState("");
  const [error, setError] = useState<UserFailure | null>(null);
  const [done, setDone] = useState(false);
  const [busy, setBusy] = useState(false);
  const redirectTimer = useRef<ReturnType<typeof setTimeout> | null>(null);

  useEffect(() => () => {
    if (redirectTimer.current) clearTimeout(redirectTimer.current);
  }, []);

  async function onSubmit(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError(null);

    if (password.length < 8) {
      return setError({ message: "Password must be at least 8 characters.", recovery: "edit" });
    }
    if (password !== confirm) {
      return setError({ message: "Passwords do not match.", recovery: "edit" });
    }

    setBusy(true);
    try {
      const supabase = createClient();
      const { error: updateError } = await supabase.auth.updateUser({ password });
      if (updateError) throw updateError;

      setDone(true);
      // Brief pause so the confirmation is actually readable before we navigate.
      redirectTimer.current = setTimeout(() => {
        router.push("/dashboard");
        router.refresh();
      }, 1200);
    } catch (caught) {
      setError(userFailure("password", caught));
      setBusy(false);
    }
  }

  if (done) {
    return (
      <div className="mf-panel p-8 text-center">
        <span className="mx-auto mb-4 flex size-11 items-center justify-center rounded-xl border border-ok/25 bg-ok-dim text-ok">
          <Check className="size-5" />
        </span>
        <h1 className="font-display text-xl font-bold text-ink">
          Password updated
        </h1>
        <p className="mt-2 text-[13px] leading-relaxed text-ink-tertiary">
          Taking you to your dashboard…
        </p>
      </div>
    );
  }

  return (
    <div className="mf-panel relative overflow-hidden border border-white/[0.1] bg-surface-overlay/95 p-6 sm:p-7 shadow-2xl backdrop-blur-xl">
      {/* Ambient glow accent inside panel */}
      <div
        aria-hidden="true"
        className="pointer-events-none absolute -top-24 left-1/2 -translate-x-1/2 size-48 rounded-full bg-brand-400/12 blur-3xl"
      />

      <div className="space-y-1">
        <p className="font-mono text-[10.5px] font-semibold uppercase tracking-[0.16em] text-brand-300">
          Account Recovery
        </p>
        <h1 className="font-display text-xl font-bold tracking-tight text-ink">
          Choose a new password
        </h1>
        <p className="text-[13px] leading-relaxed text-ink-tertiary">
          Signing in on other devices will still work until those sessions expire.
        </p>
      </div>

      <form onSubmit={onSubmit} className="mt-6 space-y-4">
        <PasswordField
          id={`${uid}-password`}
          label="New password"
          value={password}
          onChange={setPassword}
          placeholder="At least 8 characters"
        />
        <PasswordField
          id={`${uid}-confirm`}
          label="Confirm password"
          value={confirm}
          onChange={setConfirm}
          placeholder="Repeat your password"
        />

        {confirm.length > 0 && confirm !== password ? (
          <p className="text-xs text-danger">Passwords do not match.</p>
        ) : null}

        {error ? <RecoveryNotice failure={error} returnTo="/reset-password" /> : null}

        <button
          type="submit"
          disabled={busy}
          className={cn(
            "group relative flex h-11 w-full items-center justify-center gap-2 rounded-full bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] text-xs font-bold uppercase tracking-wider text-brand-fg shadow-btn-3d",
            "transition-all duration-200 hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-active disabled:opacity-60 disabled:cursor-not-allowed disabled:hover:translate-y-0 cursor-pointer",
          )}
        >
          {busy ? <Loader2 className="size-4 animate-spin" /> : "Update password"}
        </button>
      </form>
    </div>
  );
}
