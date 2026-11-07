"use client";

import { readUserResponse, userFailure } from "@/lib/user-errors";
import { captureSignupChannel } from "@/lib/signup-acquisition-client";
import { useEffect, useId, useMemo, useState } from "react";
import { useRouter, useSearchParams } from "next/navigation";
import { AnimatePresence, motion } from "framer-motion";
import {
  AlertCircle,
  ArrowLeft,
  ArrowRight,
  Check,
  Eye,
  EyeOff,
  Loader2,
  Lock,
  Mail,
  MailCheck,
  Sparkles,
  UserRound,
} from "lucide-react";
import { createClient } from "@/lib/supabase/client";
import { absoluteUrl } from "@/lib/config";
import { planCopy } from "@/lib/plans";
import { normalizeNextPath, withRequestedPlan } from "@/lib/safe-next";
import { cn } from "@/lib/utils";
import { TurnstileCheck } from "./turnstile-check";

type Mode = "signin" | "signup" | "reset";

const COPY: Record<Mode, { title: string; subtitle: string; submit: string }> = {
  signin: {
    title: "Welcome back",
    subtitle: "Sign in to manage your plan, credits and downloads.",
    submit: "Sign in",
  },
  signup: {
    title: "Create your account",
    subtitle: "Free to start. No card required.",
    submit: "Create account",
  },
  reset: {
    title: "Reset your password",
    subtitle: "We'll email you a link to choose a new one.",
    submit: "Send reset link",
  },
};

const EASE = [0.16, 1, 0.3, 1] as const;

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

// Apple mark from Bootstrap Icons (MIT; see THIRD_PARTY_LICENSES.md).
function AppleIcon({ className }: { className?: string }) {
  return (
    <svg className={className} viewBox="0 0 16 16" fill="currentColor" aria-hidden="true">
      <path d="M11.182.008C11.148-.03 9.923.023 8.857 1.18c-1.066 1.156-.902 2.482-.878 2.516s1.52.087 2.475-1.258.762-2.391.728-2.43m3.314 11.733c-.048-.096-2.325-1.234-2.113-3.422s1.675-2.789 1.698-2.854-.597-.79-1.254-1.157a3.7 3.7 0 0 0-1.563-.434c-.108-.003-.483-.095-1.254.116-.508.139-1.653.589-1.968.607-.316.018-1.256-.522-2.267-.665-.647-.125-1.333.131-1.824.328-.49.196-1.422.754-2.074 2.237-.652 1.482-.311 3.83-.067 4.56s.625 1.924 1.273 2.796c.576.984 1.34 1.667 1.659 1.899s1.219.386 1.843.067c.502-.308 1.408-.485 1.766-.472.357.013 1.061.154 1.782.539.571.197 1.111.115 1.652-.105.541-.221 1.324-1.059 2.238-2.758q.52-1.185.473-1.282" />
    </svg>
  );
}

/* ── Field shell ─────────────────────────────────────────────────────────────
   One wrapper for every input so focus, hover and icon-tint behave identically
   across the form. */
const shell =
  "group flex h-12 items-center gap-3 rounded-xl border border-white/[0.09] bg-white/[0.025] px-4 transition-[border-color,background-color,box-shadow] duration-200 hover:border-white/[0.16] focus-within:border-brand-400/70 focus-within:bg-black/40 focus-within:ring-4 focus-within:ring-brand-400/10 [html[data-theme=light]_&]:border-black/[0.1] [html[data-theme=light]_&]:bg-[#FFF7ED]/70 [html[data-theme=light]_&]:hover:border-black/[0.2] [html[data-theme=light]_&]:focus-within:bg-white [html[data-theme=light]_&]:focus-within:border-brand-400";

const input =
  "w-full bg-transparent text-base text-ink caret-brand-400 outline-none placeholder:text-ink-faint sm:text-[14.5px]";

const iconCls =
  "size-4 shrink-0 text-ink-faint transition-colors duration-200 group-focus-within:text-brand-400";

const labelCls = "block text-[13px] font-medium text-ink-secondary";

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
        className="shrink-0 cursor-pointer rounded-md p-1 text-ink-faint transition-colors hover:bg-white/[0.06] hover:text-ink disabled:opacity-50"
      >
        {visible ? <EyeOff className="size-4" /> : <Eye className="size-4" />}
      </button>
    </div>
  );
}

/** Height-animated block for fields that only exist in one mode. */
function Reveal({ show, children }: { show: boolean; children: React.ReactNode }) {
  return (
    <AnimatePresence initial={false}>
      {show ? (
        <motion.div
          initial={{ opacity: 0, height: 0 }}
          animate={{ opacity: 1, height: "auto" }}
          exit={{ opacity: 0, height: 0 }}
          transition={{ duration: 0.25, ease: EASE }}
          className="overflow-hidden"
        >
          {children}
        </motion.div>
      ) : null}
    </AnimatePresence>
  );
}

export function AuthForm({ turnstileSiteKey }: { turnstileSiteKey: string }) {
  const searchParams = useSearchParams();
  const router = useRouter();
  const supabase = useMemo(() => createClient(), []);
  const uid = useId();
  const errorId = `${uid}-auth-error`;

  const requestedPlan = searchParams.get("plan");
  const plan = requestedPlan ? planCopy(requestedPlan) : undefined;
  const next = normalizeNextPath(searchParams.get("next"));
  const postAuthPath = withRequestedPlan(next, requestedPlan);

  const [mode, setMode] = useState<Mode>(() =>
    searchParams.get("mode") === "signup" ? "signup" : searchParams.get("mode") === "reset" ? "reset" : "signin",
  );
  const [fullName, setFullName] = useState("");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [confirm, setConfirm] = useState("");
  const [error, setError] = useState<string | null>(() =>
    searchParams.get("auth_error") === "link"
      ? "That link has expired or was already used. Sign in, or request a new one."
      : searchParams.get("auth_error") === "oauth"
        ? "Sign-in wasn’t completed. Try again, or choose another sign-in method."
        : searchParams.get("reauth") === "delete"
          ? "For your security, sign in again to delete your account."
          : null,
  );
  // A sent confirmation or reset email replaces the form with a check-inbox view.
  const [sentTo, setSentTo] = useState<{ email: string; kind: "confirm" | "reset" } | null>(null);
  const [busy, setBusy] = useState(false);
  const [submittingProvider, setSubmittingProvider] = useState<"google" | "apple" | null>(null);
  const [turnstileToken, setTurnstileToken] = useState<string | null>(null);
  const [challengeAttempt, setChallengeAttempt] = useState(0);

  const isSignup = mode === "signup";
  const isReset = mode === "reset";
  const strength = scorePassword(password);
  const copy = COPY[mode];

  function switchMode(nextMode: Mode) {
    if (busy) return;
    setMode(nextMode);
    setTurnstileToken(null);
    setChallengeAttempt((attempt) => attempt + 1);
    setError(null);
    setSentTo(null);
  }

  /** Native form submit — Enter works, and the browser runs its own validation first. */
  useEffect(() => { captureSignupChannel(); }, []);

  async function onSubmit(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError(null);

    if (isSignup) {
      if (!fullName.trim()) return setError("Enter your full name to create an account.");
      if (password.length < 8)
        return setError("Choose a password with at least 8 characters.");
      if (password !== confirm) return setError("Passwords do not match.");
    }

    if (!turnstileToken) return setError("Complete the security check and try again.");
    setBusy(true);
    try {
      const response = await fetch(`/api/auth/${mode}`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        credentials: "same-origin",
        body: JSON.stringify({ email, password: isReset ? undefined : password,
          fullName: isSignup ? fullName : undefined, next, plan: requestedPlan, turnstileToken }),
        signal: AbortSignal.timeout(20_000),
      });
      const result = await readUserResponse<{ signedIn?: boolean }>(response, mode);
      if (isReset) {
        setSentTo({ email, kind: "reset" });
      } else if (isSignup) {
        // Supabase returns a session immediately only when email confirmation
        // is disabled; otherwise the user must click the emailed link.
        if (result.signedIn) {
          router.push(postAuthPath);
          router.refresh();
          return;
        }
        setSentTo({ email, kind: "confirm" });
      } else {
        router.push(postAuthPath);
        router.refresh();
      }
    } catch (caught) {
      setError(userFailure(mode, caught).message);
    } finally {
      setBusy(false);
      setTurnstileToken(null);
      setChallengeAttempt((attempt) => attempt + 1);
    }
  }

  async function signInWithProvider(provider: "google" | "apple") {
    if (busy) return;
    setError(null);
    setBusy(true);
    setSubmittingProvider(provider);
    const redirectTo = absoluteUrl(
      `/auth/callback?next=${encodeURIComponent(postAuthPath)}`,
    );
    try {
      const { error: oauthError } = await supabase.auth.signInWithOAuth({
        provider, options: { redirectTo },
      });
      if (oauthError) throw oauthError;
    } catch (error) {
      setError(userFailure(provider, error).message);
      setBusy(false);
      setSubmittingProvider(null);
    }
  }

  /* ── Check-your-inbox view ─────────────────────────────────────────────── */
  if (sentTo) {
    return (
      <motion.div
        key="sent"
        initial={{ opacity: 0, y: 8 }}
        animate={{ opacity: 1, y: 0 }}
        transition={{ duration: 0.3, ease: EASE }}
        role="status"
        className="flex flex-col items-center py-6 text-center"
      >
        <span className="flex size-14 items-center justify-center rounded-2xl border border-ok/25 bg-ok/10 text-ok">
          <MailCheck className="size-6" />
        </span>
        <h1 className="mt-6 font-display text-[26px] font-bold tracking-[-0.02em] text-ink">
          Check your inbox
        </h1>
        <p className="mt-2 max-w-[34ch] text-[14.5px] leading-relaxed text-ink-secondary">
          {sentTo.kind === "confirm"
            ? "We sent a confirmation link to "
            : "We sent a password reset link to "}
          <span className="font-semibold text-ink">{sentTo.email}</span>.
          {sentTo.kind === "confirm" ? " Open it to activate your account." : ""}
        </p>
        <p className="mt-4 text-[13px] text-ink-tertiary">
          Nothing there? Check spam, or{" "}
          <button
            type="button"
            onClick={() => { setSentTo(null); setTurnstileToken(null); setChallengeAttempt((attempt) => attempt + 1); }}
            className="cursor-pointer font-semibold text-brand-300 hover:text-brand-200"
          >
            try a different email
          </button>
          .
        </p>
        <button
          type="button"
          onClick={() => switchMode("signin")}
          className="mt-8 inline-flex cursor-pointer items-center gap-1.5 text-[13px] font-semibold text-ink-secondary transition-colors hover:text-ink"
        >
          <ArrowLeft className="size-3.5" />
          Back to sign in
        </button>
      </motion.div>
    );
  }

  return (
    <div>
      {/* ── Heading ──────────────────────────────────────────────────────── */}
      <AnimatePresence mode="wait" initial={false}>
        <motion.div
          key={mode}
          initial={{ opacity: 0, y: 6 }}
          animate={{ opacity: 1, y: 0 }}
          exit={{ opacity: 0, y: -4 }}
          transition={{ duration: 0.2, ease: EASE }}
        >
          <h1 className="font-display text-[28px] leading-tight font-bold tracking-[-0.025em] text-ink">
            {copy.title}
          </h1>
          <p className="mt-1.5 text-[14.5px] text-ink-secondary">{copy.subtitle}</p>
        </motion.div>
      </AnimatePresence>

      {/* Coming from a plan on /pricing: say where sign-in leads. */}
      {plan && plan.fallbackUsdCents > 0 && !isReset ? (
        <div className="mt-5 flex items-center gap-2.5 rounded-xl border border-brand-400/25 bg-brand-400/[0.07] px-3.5 py-2.5 text-[13px] text-ink-secondary">
          <Sparkles className="size-4 shrink-0 text-brand-300" />
          <span>
            Next, you&rsquo;ll finish checkout for{" "}
            <span className="font-semibold text-ink">{plan.name}</span>.
          </span>
        </div>
      ) : null}

      {/* ── Mode switch ──────────────────────────────────────────────────── */}
      {!isReset ? (
        <div
          role="tablist"
          aria-label="Sign in or create an account"
          className="relative mt-6 grid grid-cols-2 rounded-xl border border-white/[0.06] bg-black/40 p-1 [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-[#FFF7ED]"
        >
          {(
            [
              ["signin", "Sign in"],
              ["signup", "Create account"],
            ] as const
          ).map(([value, label]) => (
            <button
              key={value}
              type="button"
              role="tab"
              disabled={busy}
              aria-selected={mode === value}
              onClick={() => switchMode(value)}
              className={cn(
                "relative cursor-pointer rounded-lg py-2.5 text-[13.5px] font-semibold transition-colors duration-200 select-none",
                mode === value ? "text-white [html[data-theme=light]_&]:text-[#171717]" : "text-ink-tertiary hover:text-ink-secondary",
              )}
            >
              {mode === value ? (
                <motion.span
                  layoutId="auth-tab-active-pill"
                  className="absolute inset-0 rounded-lg border border-white/[0.1] bg-white/[0.08] shadow-sm [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:shadow-sm"
                  transition={{ type: "spring", stiffness: 450, damping: 35 }}
                />
              ) : null}
              <span className="relative">{label}</span>
            </button>
          ))}
        </div>
      ) : null}

      {/* ── OAuth ────────────────────────────────────────────────────────── */}
      <Reveal show={!isReset}>
        <button
          type="button"
          onClick={() => signInWithProvider("google")}
          disabled={busy}
          aria-busy={submittingProvider === "google"}
          className="mt-5 flex h-12 w-full cursor-pointer items-center justify-center gap-2.5 rounded-xl border border-white/[0.1] bg-white/[0.04] px-4 text-[14px] font-semibold text-ink transition-[border-color,background-color] duration-200 hover:border-white/[0.2] hover:bg-white/[0.07] disabled:cursor-not-allowed disabled:opacity-50 [html[data-theme=light]_&]:border-black/[0.1] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:hover:bg-black/[0.02] [html[data-theme=light]_&]:shadow-sm"
        >
          {submittingProvider === "google" ? <Loader2 className="size-[18px] animate-spin" aria-hidden="true" /> : <GoogleIcon className="size-[18px] shrink-0" />}
          Continue with Google
        </button>

        <button
          type="button"
          onClick={() => signInWithProvider("apple")}
          disabled={busy}
          aria-busy={submittingProvider === "apple"}
          className="mt-3 flex h-12 w-full cursor-pointer items-center justify-center gap-2.5 rounded-xl bg-white px-4 text-[14px] font-semibold text-black transition-colors duration-200 hover:bg-white/90 disabled:cursor-not-allowed disabled:opacity-50 [html[data-theme=light]_&]:bg-[#171717] [html[data-theme=light]_&]:text-white [html[data-theme=light]_&]:hover:bg-[#262626]"
        >
          {submittingProvider === "apple" ? <Loader2 className="size-[18px] animate-spin" aria-hidden="true" /> : <AppleIcon className="size-[18px] shrink-0" />}
          Continue with Apple
        </button>

        <div className="my-5 flex items-center gap-3">
          <span className="h-px flex-1 bg-white/[0.07] [html[data-theme=light]_&]:bg-black/[0.08]" />
          <span className="text-[12px] text-ink-faint">or continue with email</span>
          <span className="h-px flex-1 bg-white/[0.07] [html[data-theme=light]_&]:bg-black/[0.08]" />
        </div>
      </Reveal>

      {/* ── Credentials ──────────────────────────────────────────────────── */}
      <form onSubmit={onSubmit} className={cn("flex flex-col", isReset && "mt-6")}>
        <Reveal show={isSignup}>
          <div className="space-y-2 pb-4">
            <label htmlFor={`${uid}-name`} className={labelCls}>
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
        </Reveal>

        <div className="space-y-2">
          <label htmlFor={`${uid}-email`} className={labelCls}>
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

        <Reveal show={!isReset}>
          <div className="space-y-2 pt-4">
            <div className="flex items-baseline justify-between gap-3">
              <label htmlFor={`${uid}-password`} className={labelCls}>
                Password
              </label>
              {!isSignup ? (
                <button
                  type="button"
                  onClick={() => switchMode("reset")}
                  className="cursor-pointer text-[13px] font-medium text-brand-300 transition-colors hover:text-brand-200"
                >
                  Forgot password?
                </button>
              ) : null}
            </div>
            <PasswordField
              id={`${uid}-password`}
              value={password}
              onChange={setPassword}
              placeholder={isSignup ? "At least 8 characters" : "Your password"}
              autoComplete={isSignup ? "new-password" : "current-password"}
              disabled={isReset}
              required={!isReset}
              ariaInvalid={Boolean(error)}
              ariaDescribedBy={error ? errorId : undefined}
            />

            {/* Strength meter: only while choosing a new password. */}
            <Reveal show={isSignup && password.length > 0}>
              <div className="flex items-center gap-2.5 pt-1">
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
                    "text-[12px] font-medium",
                    strength.score <= 1
                      ? "text-danger"
                      : strength.score === 2
                        ? "text-warn"
                        : "text-ok",
                  )}
                >
                  {strength.label}
                </span>
              </div>
            </Reveal>
          </div>
        </Reveal>

        <Reveal show={isSignup}>
          <div className="space-y-2 pt-4">
            <label htmlFor={`${uid}-confirm`} className={labelCls}>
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
              <p className="text-[12.5px] text-danger">Passwords do not match.</p>
            ) : null}
          </div>
        </Reveal>

        <TurnstileCheck key={`${mode}-${challengeAttempt}`} siteKey={turnstileSiteKey}
          action={mode} onToken={setTurnstileToken} onError={setError} />

        {/* ── Feedback ─────────────────────────────────────────────────── */}
        <div aria-live="polite" aria-atomic="true">
          <AnimatePresence initial={false}>
            {error ? (
              <motion.p
                key="error"
                id={errorId}
                role="alert"
                initial={{ opacity: 0, height: 0 }}
                animate={{ opacity: 1, height: "auto" }}
                exit={{ opacity: 0, height: 0 }}
                transition={{ duration: 0.2, ease: EASE }}
                className="overflow-hidden"
              >
                <span className="mt-4 flex items-start gap-2 rounded-xl border border-danger/25 bg-danger-dim px-3.5 py-2.5 text-[13.5px] leading-relaxed text-danger">
                  <AlertCircle className="mt-0.5 size-4 shrink-0" />
                  {error}
                </span>
              </motion.p>
            ) : null}
          </AnimatePresence>
        </div>

        <button
          type="submit"
          disabled={busy || !turnstileToken}
          className="group mt-5 flex h-12 w-full cursor-pointer items-center justify-center gap-2 rounded-full bg-brand-400 text-[14.5px] font-bold text-brand-fg shadow-btn-3d transition-[background-color,box-shadow] duration-200 hover:bg-brand-hover hover:shadow-btn-3d-hover disabled:cursor-not-allowed disabled:opacity-60"
        >
          {busy ? (
            <Loader2 className="size-4 animate-spin" />
          ) : (
            <>
              {copy.submit}
              <ArrowRight className="size-4 transition-transform duration-200 group-hover:translate-x-0.5" />
            </>
          )}
        </button>
      </form>

      {/* ── Footnotes per mode ───────────────────────────────────────────── */}
      {isReset ? (
        <button
          type="button"
          onClick={() => switchMode("signin")}
          className="mx-auto mt-6 flex cursor-pointer items-center gap-1.5 text-[13px] font-semibold text-ink-secondary transition-colors hover:text-ink"
        >
          <ArrowLeft className="size-3.5" />
          Back to sign in
        </button>
      ) : null}

      <Reveal show={isSignup}>
        <p className="pt-4 text-center text-[12.5px] leading-relaxed text-ink-tertiary">
          By creating an account you agree to the{" "}
          <a href="/terms" className="text-ink-secondary underline underline-offset-2 hover:text-ink">
            Terms
          </a>{" "}
          and{" "}
          <a href="/privacy" className="text-ink-secondary underline underline-offset-2 hover:text-ink">
            Privacy Policy
          </a>
          .
        </p>
      </Reveal>

      {/* Hidden when arriving for a paid plan — the banner above already sets that expectation. */}
      {!isSignup && !isReset && !plan ? (
        <p className="mt-6 flex items-center justify-center gap-1.5 text-[12.5px] text-ink-tertiary">
          <Check className="size-3.5 text-ok" />
          New here? A free plan is included — no card required.
        </p>
      ) : null}
    </div>
  );
}
