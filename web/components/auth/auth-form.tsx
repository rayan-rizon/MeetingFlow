"use client";

import { useId, useMemo, useState } from "react";
import { useRouter, useSearchParams } from "next/navigation";
import { AnimatePresence, motion } from "framer-motion";
import {
  AlertCircle,
  ArrowRight,
  Check,
  Eye,
  EyeOff,
  Loader2,
  Lock,
  Mail,
  UserRound,
} from "lucide-react";
import { createClient } from "@/lib/supabase/client";
import { absoluteUrl } from "@/lib/config";
import { normalizeNextPath, withRequestedPlan } from "@/lib/safe-next";
import { cn } from "@/lib/utils";

type Mode = "signin" | "signup";

function GoogleIcon({ className }: { className?: string }) {
  return (
    <svg className={className} viewBox="0 0 24 24" aria-hidden="true">
      <path d="M22.56 12.25c0-.78-.07-1.53-.2-2.25H12v4.26h5.92c-.26 1.37-1.04 2.53-2.21 3.31v2.77h3.57c2.08-1.92 3.28-4.74 3.28-8.09z" fill="#4285F4" />
      <path d="M12 23c2.97 0 5.46-.98 7.28-2.66l-3.57-2.77c-.98.66-2.23 1.06-3.71 1.06-2.86 0-5.29-1.93-6.16-4.53H2.18v2.84C3.99 20.53 7.7 23 12 23z" fill="#34A853" />
      <path d="M5.84 14.09c-.22-.66-.35-1.36-.35-2.09s.13-1.43.35-2.09V7.07H2.18C1.43 8.55 1 10.22 1 12s.43 3.45 1.18 4.93l2.85-2.22.81-.62z" fill="#FBBC05" />
      <path d="M12 5.38c1.62 0 3.06.56 4.21 1.64l3.15-3.15C17.45 2.09 14.97 1 12 1 7.7 1 3.99 3.47 2.18 7.07l3.66 2.84c.87-2.6 3.3-4.53 6.16-4.53z" fill="#EA4335" />
    </svg>
  );
}

/* ── Field shell ─────────────────────────────────────────────────────────────
   One wrapper for every input so focus, hover and icon-tint behave identically
   across the form. */
const shell =
  "group flex h-11 items-center gap-2.5 rounded-xl border border-white/[0.08] bg-black/25 px-3.5 transition-all duration-200 focus-within:border-brand-400/70 focus-within:bg-black/40 focus-within:ring-2 focus-within:ring-brand-400/15 hover:border-white/[0.16]";

const input =
  "w-full bg-transparent text-base sm:text-[13.5px] text-ink caret-brand-400 outline-none placeholder:text-ink-faint";

const iconCls =
  "size-4 shrink-0 text-ink-faint transition-colors duration-200 group-focus-within:text-brand-400";

/**
 * Password strength is scored on length and character variety, not on a
 * dictionary check — it is a nudge, not a gate. The only hard rule is the
 * 8-character minimum Supabase enforces server-side.
 */
function scorePassword(value: string): { score: 0 | 1 | 2 | 3; label: string } {
  if (value.length < 8) return { score: 0, label: "Too short" };
  const variety =
    Number(/[a-z]/.test(value)) +
    Number(/[A-Z]/.test(value)) +
    Number(/\d/.test(value)) +
    Number(/[^A-Za-z0-9]/.test(value));
  if (value.length >= 14 && variety >= 3) return { score: 3, label: "Strong" };
  if (value.length >= 10 && variety >= 2) return { score: 2, label: "Good" };
  return { score: 1, label: "Weak" };
}

function PasswordField({
  id,
  value,
  onChange,
  placeholder,
  autoComplete,
  disabled,
  required = true,
  ariaInvalid,
  ariaDescribedBy,
}: {
  id: string;
  value: string;
  onChange: (next: string) => void;
  placeholder: string;
  autoComplete: "current-password" | "new-password";
  disabled?: boolean;
  required?: boolean;
  ariaInvalid?: boolean;
  ariaDescribedBy?: string;
}) {
  const [visible, setVisible] = useState(false);

  return (
    <div className={shell}>
      <Lock className={iconCls} />
      <input
        id={id}
        name={autoComplete === "new-password" ? "new-password" : "password"}
        type={visible ? "text" : "password"}
        value={value}
        onChange={(event) => onChange(event.target.value)}
        placeholder={placeholder}
        autoComplete={autoComplete}
        required={required}
        disabled={disabled}
        minLength={8}
        aria-invalid={ariaInvalid}
        aria-describedby={ariaDescribedBy}
        className={input}
      />
      <button
        type="button"
        disabled={disabled}
        onClick={() => setVisible((v) => !v)}
        aria-label={visible ? "Hide password" : "Show password"}
        aria-pressed={visible}
        className="shrink-0 rounded-md p-1 text-ink-faint transition-colors hover:bg-white/[0.06] hover:text-ink cursor-pointer disabled:opacity-50 active:scale-[0.96]"
      >
        {visible ? <EyeOff className="size-4" /> : <Eye className="size-4" />}
      </button>
    </div>
  );
}

export function AuthForm() {
  const searchParams = useSearchParams();
  const router = useRouter();
  const supabase = useMemo(() => createClient(), []);
  const uid = useId();
  const errorId = `${uid}-auth-error`;
  const successId = `${uid}-auth-success`;

  const requestedPlan = searchParams.get("plan");
  const next = normalizeNextPath(searchParams.get("next"));
  const postAuthPath = withRequestedPlan(next, requestedPlan);

  const [mode, setMode] = useState<Mode>("signin");
  const [fullName, setFullName] = useState("");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [confirm, setConfirm] = useState("");
  const [error, setError] = useState<string | null>(() =>
    searchParams.get("auth_error") === "link"
      ? "That link has expired or was already used. Sign in, or request a new one."
      : null,
  );
  const [success, setSuccess] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [resetBusy, setResetBusy] = useState(false);

  const isSignup = mode === "signup";
  const strength = scorePassword(password);

  function switchMode(nextMode: Mode) {
    setMode(nextMode);
    setError(null);
    setSuccess(null);
  }

  /** Native form submit — Enter works, and the browser runs its own validation first. */
  async function onSubmit(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError(null);
    setSuccess(null);

    if (isSignup) {
      if (!fullName.trim()) return setError("Enter your full name to create an account.");
      if (password.length < 8)
        return setError("Choose a password with at least 8 characters.");
      if (password !== confirm) return setError("Passwords do not match.");
    }

    setBusy(true);
    try {
      if (isSignup) {
        const { data, error: signUpError } = await supabase.auth.signUp({
          email,
          password,
          options: {
            data: { full_name: fullName.trim() },
            emailRedirectTo: absoluteUrl(
              `/auth/callback?next=${encodeURIComponent(postAuthPath)}`,
            ),
          },
        });
        if (signUpError) throw signUpError;

        // Supabase returns a session immediately only when email confirmation
        // is disabled; otherwise the user must click the emailed link.
        if (data.session) {
          router.push(postAuthPath);
          router.refresh();
          return;
        }
        setSuccess(`Check ${email} for a link to confirm your account.`);
      } else {
        const { error: signInError } = await supabase.auth.signInWithPassword({
          email,
          password,
        });
        if (signInError) throw signInError;
        router.push(postAuthPath);
        router.refresh();
      }
    } catch (caught) {
      setError(
        caught instanceof Error ? caught.message : "Authentication failed.",
      );
    } finally {
      setBusy(false);
    }
  }

  async function signInWithGoogle() {
    setError(null);
    setBusy(true);
    const redirectTo = absoluteUrl(
      `/auth/callback?next=${encodeURIComponent(postAuthPath)}`,
    );
    const { error: oauthError } = await supabase.auth.signInWithOAuth({
      provider: "google",
      options: { redirectTo },
    });
    if (oauthError) {
      setBusy(false);
      setError(oauthError.message);
    }
  }

  async function sendReset() {
    setError(null);
    setSuccess(null);
    if (!email) return setError("Enter your email address to request a reset link.");

    setResetBusy(true);
    try {
      const { error: resetError } = await supabase.auth.resetPasswordForEmail(
        email,
        { redirectTo: absoluteUrl("/auth/callback?next=/reset-password") },
      );
      if (resetError) throw resetError;
      setSuccess(`Password reset link sent to ${email}.`);
    } catch (caught) {
      setError(
        caught instanceof Error
          ? caught.message
          : "Unable to send the password reset email. Check your connection and try again.",
      );
    } finally {
      setResetBusy(false);
    }
  }

  return (
    <div className="mf-panel relative overflow-hidden border border-white/[0.1] bg-surface-overlay/95 shadow-2xl backdrop-blur-xl">
      {/* Ambient glow accent inside panel */}
      <div
        aria-hidden="true"
        className="pointer-events-none absolute -top-24 left-1/2 -translate-x-1/2 size-48 rounded-full bg-brand-400/12 blur-3xl"
      />

      {/* ── Mode switch (Segmented pill control with animated sliding highlight) ──── */}
      <div className="border-b border-hairline-subtle/80 bg-white/[0.015] p-2.5">
        <div
          role="tablist"
          aria-label="Authentication mode"
          className="relative grid grid-cols-2 rounded-xl border border-white/[0.05] bg-black/40 p-1"
        >
          <button
            type="button"
            role="tab"
            aria-selected={mode === "signin"}
            onClick={() => switchMode("signin")}
            className={cn(
              "relative z-10 rounded-lg py-2 text-xs font-semibold tracking-tight transition-colors duration-200 cursor-pointer select-none active:scale-[0.97]",
              mode === "signin"
                ? "text-white"
                : "text-ink-tertiary hover:text-ink-secondary",
            )}
          >
            {mode === "signin" && (
              <motion.span
                layoutId="auth-tab-active-pill"
                className="absolute inset-0 rounded-lg border border-white/[0.1] bg-white/[0.09] shadow-sm"
                transition={{ type: "spring", stiffness: 450, damping: 35 }}
              />
            )}
            <span className="relative z-10">Sign In</span>
          </button>
          <button
            type="button"
            role="tab"
            aria-selected={mode === "signup"}
            onClick={() => switchMode("signup")}
            className={cn(
              "relative z-10 rounded-lg py-2 text-xs font-semibold tracking-tight transition-colors duration-200 cursor-pointer select-none active:scale-[0.97]",
              mode === "signup"
                ? "text-white"
                : "text-ink-tertiary hover:text-ink-secondary",
            )}
          >
            {mode === "signup" && (
              <motion.span
                layoutId="auth-tab-active-pill"
                className="absolute inset-0 rounded-lg border border-white/[0.1] bg-white/[0.09] shadow-sm"
                transition={{ type: "spring", stiffness: 450, damping: 35 }}
              />
            )}
            <span className="relative z-10">Create Account</span>
          </button>
        </div>
      </div>

      <div className="p-6 sm:p-7">
        <div className="space-y-1">
          <p className="font-mono text-[10.5px] font-semibold uppercase tracking-[0.16em] text-brand-300 transition-colors duration-200">
            {isSignup ? "Get Started" : "Welcome Back"}
          </p>
          <h2 className="font-display text-xl font-bold tracking-tight text-ink transition-all duration-200">
            {isSignup ? "Create your account" : "Sign in to Meeting Flow"}
          </h2>
          <p className="min-h-[2.5rem] text-[13px] leading-relaxed text-ink-tertiary transition-all duration-200">
            {isSignup
              ? "Free to start — get instant access to live meeting assistance."
              : "Enter your credentials to access your workspace and downloads."}
          </p>
        </div>

        {/* ── OAuth ─────────────────────────────────────────────────────── */}
        <button
          type="button"
          onClick={signInWithGoogle}
          disabled={busy}
          className="group mt-5 flex h-11 w-full items-center justify-center gap-2.5 rounded-xl border border-white/[0.09] bg-white/[0.035] px-4 text-[13px] font-medium text-ink transition-all duration-200 hover:border-white/[0.18] hover:bg-white/[0.07] active:scale-[0.99] disabled:opacity-50 cursor-pointer"
        >
          <GoogleIcon className="size-4 shrink-0 transition-transform duration-200 group-hover:scale-110" />
          <span>Continue with Google</span>
        </button>

        <div className="my-5 flex items-center gap-3">
          <span className="h-px flex-1 bg-hairline-subtle" />
          <span className="font-mono text-[10px] uppercase tracking-[0.2em] text-ink-faint">
            or with email
          </span>
          <span className="h-px flex-1 bg-hairline-subtle" />
        </div>

        {/* ── Credentials ───────────────────────────────────────────────── */}
        <form onSubmit={onSubmit} className="flex flex-col" noValidate={false}>
          {/* Full name field (Sign Up only) */}
          <AnimatePresence initial={false}>
            {isSignup && (
              <motion.div
                key="signup-fullname"
                initial={{ opacity: 0, height: 0 }}
                animate={{ opacity: 1, height: "auto" }}
                exit={{ opacity: 0, height: 0 }}
                transition={{ duration: 0.25, ease: [0.16, 1, 0.3, 1] }}
                className="overflow-hidden"
              >
                <div className="space-y-1.5 pb-3.5">
                  <label
                    htmlFor={`${uid}-name`}
                    className="block text-xs font-medium text-ink-secondary"
                  >
                    Full name
                  </label>
                  <div className={shell}>
                    <UserRound className={iconCls} />
                    <input
                      id={`${uid}-name`}
                      name="name"
                      value={fullName}
                      onChange={(event) => setFullName(event.target.value)}
                      placeholder="Alex Morgan"
                      autoComplete="name"
                      required={isSignup}
                      aria-invalid={Boolean(error)}
                      aria-describedby={error ? errorId : undefined}
                      className={input}
                    />
                  </div>
                </div>
              </motion.div>
            )}
          </AnimatePresence>

          <div className="space-y-1.5">
            <label
              htmlFor={`${uid}-email`}
              className="block text-xs font-medium text-ink-secondary"
            >
              Email
            </label>
            <div className={shell}>
              <Mail className={iconCls} />
              <input
                id={`${uid}-email`}
                name="email"
                type="email"
                inputMode="email"
                value={email}
                onChange={(event) => setEmail(event.target.value)}
                placeholder="name@company.com"
                autoComplete="email"
                required
                aria-invalid={Boolean(error)}
                aria-describedby={error ? errorId : undefined}
                className={input}
              />
            </div>
          </div>

          <div className="mt-3.5 space-y-1.5">
            <div className="flex items-baseline justify-between gap-3">
              <label
                htmlFor={`${uid}-password`}
                className="block text-xs font-medium text-ink-secondary"
              >
                Password
              </label>
              {!isSignup ? (
                <button
                  type="button"
                  onClick={sendReset}
                  disabled={resetBusy}
                  className="text-xs font-semibold text-brand-300 transition-colors hover:text-brand-200 disabled:opacity-50 cursor-pointer"
                >
                  {resetBusy ? "Sending…" : "Forgot?"}
                </button>
              ) : null}
            </div>
            <PasswordField
              id={`${uid}-password`}
              value={password}
              onChange={setPassword}
              placeholder={isSignup ? "At least 8 characters" : "Your password"}
              autoComplete={isSignup ? "new-password" : "current-password"}
              ariaInvalid={Boolean(error)}
              ariaDescribedBy={error ? errorId : undefined}
            />

            {/* Strength meter: only while typing a new password. */}
            <AnimatePresence initial={false}>
              {isSignup && password.length > 0 && (
                <motion.div
                  key="pwd-strength"
                  initial={{ opacity: 0, height: 0 }}
                  animate={{ opacity: 1, height: "auto" }}
                  exit={{ opacity: 0, height: 0 }}
                  transition={{ duration: 0.2, ease: [0.16, 1, 0.3, 1] }}
                  className="overflow-hidden"
                >
                  <div className="flex items-center gap-2 pt-1.5">
                    <div className="flex flex-1 gap-1">
                      {[1, 2, 3].map((step) => (
                        <span
                          key={step}
                          className={cn(
                            "h-1 flex-1 rounded-full transition-colors duration-300",
                            strength.score >= step
                              ? strength.score === 1
                                ? "bg-danger"
                                : strength.score === 2
                                  ? "bg-warn"
                                  : "bg-ok"
                              : "bg-white/[0.08]",
                          )}
                        />
                      ))}
                    </div>
                    <span
                      className={cn(
                        "font-mono text-[10px] font-semibold uppercase tracking-[0.1em]",
                        strength.score === 0 || strength.score === 1
                          ? "text-danger"
                          : strength.score === 2
                            ? "text-warn"
                            : "text-ok",
                      )}
                    >
                      {strength.label}
                    </span>
                  </div>
                </motion.div>
              )}
            </AnimatePresence>
          </div>

          {/* Confirm password field (Sign Up only) */}
          <AnimatePresence initial={false}>
            {isSignup && (
              <motion.div
                key="signup-confirm"
                initial={{ opacity: 0, height: 0 }}
                animate={{ opacity: 1, height: "auto" }}
                exit={{ opacity: 0, height: 0 }}
                transition={{ duration: 0.25, ease: [0.16, 1, 0.3, 1] }}
                className="overflow-hidden"
              >
                <div className="space-y-1.5 pt-3.5">
                  <label
                    htmlFor={`${uid}-confirm`}
                    className="block text-xs font-medium text-ink-secondary"
                  >
                    Confirm password
                  </label>
                  <PasswordField
                    id={`${uid}-confirm`}
                    value={confirm}
                    onChange={setConfirm}
                    placeholder="Repeat your password"
                    autoComplete="new-password"
                    disabled={!isSignup}
                    required={isSignup}
                    ariaInvalid={Boolean(error)}
                    ariaDescribedBy={error ? errorId : undefined}
                  />
                  {confirm.length > 0 && confirm !== password ? (
                    <p className="text-xs text-danger pt-0.5">Passwords do not match.</p>
                  ) : null}
                </div>
              </motion.div>
            )}
          </AnimatePresence>

          {/* ── Feedback ────────────────────────────────────────────────── */}
          <div
            aria-live="polite"
            aria-atomic="true"
            className={error || success ? "mt-3.5" : ""}
          >
            <AnimatePresence mode="wait" initial={false}>
            {error ? (
              <motion.p
                key="error"
                id={errorId}
                role="alert"
                initial={{ opacity: 0, y: 6, scale: 0.98 }}
                animate={{ opacity: 1, y: 0, scale: 1 }}
                exit={{ opacity: 0, y: 3, scale: 0.99 }}
                transition={{ duration: 0.2, ease: [0.22, 1, 0.36, 1] }}
                className="flex items-start gap-2 rounded-xl border border-danger/25 bg-danger-dim px-3.5 py-2.5 text-[13px] leading-relaxed text-danger"
              >
                <AlertCircle className="mt-0.5 size-3.5 shrink-0" />
                {error}
              </motion.p>
            ) : success ? (
              <motion.p
                key="success"
                id={successId}
                role="status"
                initial={{ opacity: 0, y: 6, scale: 0.98 }}
                animate={{ opacity: 1, y: 0, scale: 1 }}
                exit={{ opacity: 0, y: 3, scale: 0.99 }}
                transition={{ duration: 0.25, ease: [0.22, 1, 0.36, 1] }}
                className="flex items-start gap-2 rounded-xl border border-ok/25 bg-ok-dim px-3.5 py-2.5 text-[13px] leading-relaxed text-ok"
              >
                <Check className="mt-0.5 size-3.5 shrink-0" />
                {success}
              </motion.p>
            ) : null}
            </AnimatePresence>
          </div>

          <button
            type="submit"
            disabled={busy}
            className="group relative mt-4 flex h-11 w-full items-center justify-center gap-2 rounded-xl bg-brand-400 text-[13px] font-bold text-brand-fg transition-all duration-200 hover:bg-brand-300 hover:shadow-[0_0_24px_rgba(255,85,0,0.35)] active:scale-[0.96] disabled:opacity-60 disabled:cursor-not-allowed cursor-pointer"
          >
            {busy ? (
              <Loader2 className="size-4 animate-spin" />
            ) : (
              <>
                <span>{isSignup ? "Create Free Account" : "Sign In"}</span>
                <ArrowRight className="size-3.5 transition-transform duration-200 group-hover:translate-x-0.5" />
              </>
            )}
          </button>
        </form>

        <p className="mt-5 text-center text-xs text-ink-tertiary">
          <span>{isSignup ? "Already have an account? " : "New to Meeting Flow? "}</span>
          <button
            type="button"
            onClick={() => switchMode(isSignup ? "signin" : "signup")}
            className="font-semibold text-brand-300 transition-colors hover:text-brand-200 cursor-pointer"
          >
            {isSignup ? "Sign in" : "Create one free"}
          </button>
        </p>

        {/* Legal terms (Sign Up only) */}
        <AnimatePresence initial={false}>
          {isSignup && (
            <motion.div
              key="signup-legal-terms"
              initial={{ opacity: 0, height: 0 }}
              animate={{ opacity: 1, height: "auto" }}
              exit={{ opacity: 0, height: 0 }}
              transition={{ duration: 0.25, ease: [0.16, 1, 0.3, 1] }}
              className="overflow-hidden"
            >
              <div className="pt-3 text-center text-[11px] leading-relaxed text-ink-faint">
                By creating an account you agree to our{" "}
                <a href="/terms" className="underline underline-offset-2 hover:text-ink-tertiary cursor-pointer">
                  Terms
                </a>{" "}
                and{" "}
                <a href="/privacy" className="underline underline-offset-2 hover:text-ink-tertiary cursor-pointer">
                  Privacy Policy
                </a>
                .
              </div>
            </motion.div>
          )}
        </AnimatePresence>
      </div>
    </div>
  );
}
