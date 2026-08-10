"use client";

import { useId, useState } from "react";
import { useRouter } from "next/navigation";
import { AlertCircle, Check, Eye, EyeOff, Loader2, Lock } from "lucide-react";
import { createClient } from "@/lib/supabase/client";
import { cn } from "@/lib/utils";

const shell =
  "group flex items-center gap-2.5 rounded-xl border border-hairline bg-white/[0.03] px-3.5 transition-colors duration-200 focus-within:border-brand-400/60 focus-within:bg-white/[0.05] hover:border-hairline-strong";

const input =
  "w-full bg-transparent py-2.5 text-sm text-ink caret-brand-400 outline-none placeholder:text-ink-faint";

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
          className="shrink-0 rounded p-0.5 text-ink-faint transition-colors hover:text-ink-secondary"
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
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState(false);
  const [busy, setBusy] = useState(false);

  async function onSubmit(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError(null);

    if (password.length < 8) {
      return setError("Password must be at least 8 characters.");
    }
    if (password !== confirm) {
      return setError("Passwords do not match.");
    }

    setBusy(true);
    try {
      const supabase = createClient();
      const { error: updateError } = await supabase.auth.updateUser({ password });
      if (updateError) throw updateError;

      setDone(true);
      // Brief pause so the confirmation is actually readable before we navigate.
      setTimeout(() => {
        router.push("/dashboard");
        router.refresh();
      }, 1200);
    } catch (caught) {
      setError(
        caught instanceof Error ? caught.message : "Could not update password.",
      );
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
    <div className="mf-panel p-6">
      <p className="mf-eyebrow">Account recovery</p>
      <h1 className="mt-2 font-display text-xl font-bold tracking-tight text-ink">
        Choose a new password
      </h1>
      <p className="mt-1.5 text-[13px] leading-relaxed text-ink-tertiary">
        Signing in on other devices will still work until those sessions expire.
      </p>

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

        <div aria-live="polite" aria-atomic="true">
          {error ? (
            <p className="flex items-start gap-2 rounded-xl border border-danger/25 bg-danger-dim px-3.5 py-2.5 text-[13px] leading-relaxed text-danger">
              <AlertCircle className="mt-0.5 size-3.5 shrink-0" />
              {error}
            </p>
          ) : null}
        </div>

        <button
          type="submit"
          disabled={busy}
          className={cn(
            "flex h-11 w-full items-center justify-center gap-2 rounded-xl bg-brand-400 text-[13px] font-bold text-brand-fg",
            "transition-colors duration-200 hover:bg-brand-300 disabled:opacity-60",
          )}
        >
          {busy ? <Loader2 className="size-4 animate-spin" /> : "Update password"}
        </button>
      </form>
    </div>
  );
}
