"use client";

import { useMemo, useState } from "react";
import { useRouter, useSearchParams } from "next/navigation";
import { createClient } from "@/lib/supabase/client";
import { absoluteUrl } from "@/lib/config";

type Mode = "signin" | "signup";

export function AuthForm() {
  const searchParams = useSearchParams();
  const router = useRouter();
  const supabase = useMemo(() => createClient(), []);
  const requestedPlan = searchParams.get("plan");
  const next = searchParams.get("next") ?? "/app";

  const [mode, setMode] = useState<Mode>("signin");
  const [fullName, setFullName] = useState("");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [confirmPassword, setConfirmPassword] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [success, setSuccess] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [resetBusy, setResetBusy] = useState(false);

  async function handleSubmit() {
    setError(null);
    setSuccess(null);

    if (!email || !password) {
      setError("Email and password are required.");
      return;
    }

    if (mode === "signup") {
      if (!fullName.trim()) {
        setError("Full name is required.");
        return;
      }
      if (password.length < 8) {
        setError("Password must be at least 8 characters.");
        return;
      }
      if (password !== confirmPassword) {
        setError("Passwords do not match.");
        return;
      }
    }

    setBusy(true);

    try {
      if (mode === "signup") {
        const { data, error: signUpError } = await supabase.auth.signUp({
          email,
          password,
          options: {
            data: {
              full_name: fullName
            },
            emailRedirectTo: absoluteUrl(`/auth/callback?next=${encodeURIComponent(next)}`)
          }
        });

        if (signUpError) {
          throw signUpError;
        }

        if (data.session) {
          router.push(next);
          router.refresh();
          return;
        }

        setSuccess("Account created. Check your email to verify the sign-in link.");
      } else {
        const { error: signInError } = await supabase.auth.signInWithPassword({
          email,
          password
        });

        if (signInError) {
          throw signInError;
        }

        router.push(next);
        router.refresh();
      }
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Authentication failed.");
    } finally {
      setBusy(false);
    }
  }

  async function handleGoogle() {
    setError(null);
    setSuccess(null);
    setBusy(true);

    const redirectTo = absoluteUrl(
      `/auth/callback?next=${encodeURIComponent(next)}${
        requestedPlan ? `&plan=${encodeURIComponent(requestedPlan)}` : ""
      }`
    );

    const { error: oauthError } = await supabase.auth.signInWithOAuth({
      provider: "google",
      options: {
        redirectTo
      }
    });

    if (oauthError) {
      setBusy(false);
      setError(oauthError.message);
    }
  }

  async function handleReset() {
    setError(null);
    setSuccess(null);

    if (!email) {
      setError("Enter your email before requesting a password reset.");
      return;
    }

    setResetBusy(true);

    try {
      const { error: resetError } = await supabase.auth.resetPasswordForEmail(email, {
        redirectTo: absoluteUrl("/auth/callback?next=/reset-password")
      });

      if (resetError) {
        throw resetError;
      }

      setSuccess("Password reset email sent.");
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Could not send reset email.");
    } finally {
      setResetBusy(false);
    }
  }

  return (
    <div className="rounded-[2rem] border border-white/10 bg-white/[0.05] p-6 shadow-halo backdrop-blur md:p-8">
      <div className="inline-flex rounded-full border border-white/10 bg-black/20 p-1">
        <button
          type="button"
          onClick={() => setMode("signin")}
          className={`rounded-full px-4 py-2 text-sm font-semibold transition ${
            mode === "signin"
              ? "bg-white text-slate-950"
              : "text-slate-300 hover:text-white"
          }`}
        >
          Sign in
        </button>
        <button
          type="button"
          onClick={() => setMode("signup")}
          className={`rounded-full px-4 py-2 text-sm font-semibold transition ${
            mode === "signup"
              ? "bg-white text-slate-950"
              : "text-slate-300 hover:text-white"
          }`}
        >
          Sign up
        </button>
      </div>

      <div className="mt-8 space-y-5">
        <div>
          <h1 className="font-display text-4xl tracking-tight text-white">
            {mode === "signup" ? "Create your account" : "Welcome back"}
          </h1>
          <p className="mt-3 text-sm leading-7 text-slate-300">
            Use the web workspace for auth, setup, billing, and desktop access.
            The live product stays native.
          </p>
        </div>

        {mode === "signup" ? (
          <label className="block">
            <span className="mb-2 block text-sm font-medium text-slate-200">
              Full name
            </span>
            <input
              value={fullName}
              onChange={(event) => setFullName(event.target.value)}
              className="w-full rounded-2xl border border-white/10 bg-slate-950/40 px-4 py-3 text-sm text-white outline-none ring-0 transition placeholder:text-slate-500 focus:border-amber-300/50"
              placeholder="Alex Morgan"
            />
          </label>
        ) : null}

        <label className="block">
          <span className="mb-2 block text-sm font-medium text-slate-200">
            Email
          </span>
          <input
            value={email}
            onChange={(event) => setEmail(event.target.value)}
            className="w-full rounded-2xl border border-white/10 bg-slate-950/40 px-4 py-3 text-sm text-white outline-none ring-0 transition placeholder:text-slate-500 focus:border-amber-300/50"
            placeholder="name@company.com"
            type="email"
          />
        </label>

        <label className="block">
          <span className="mb-2 block text-sm font-medium text-slate-200">
            Password
          </span>
          <input
            value={password}
            onChange={(event) => setPassword(event.target.value)}
            className="w-full rounded-2xl border border-white/10 bg-slate-950/40 px-4 py-3 text-sm text-white outline-none ring-0 transition placeholder:text-slate-500 focus:border-amber-300/50"
            placeholder="Minimum 8 characters"
            type="password"
          />
        </label>

        {mode === "signup" ? (
          <label className="block">
            <span className="mb-2 block text-sm font-medium text-slate-200">
              Confirm password
            </span>
            <input
              value={confirmPassword}
              onChange={(event) => setConfirmPassword(event.target.value)}
              className="w-full rounded-2xl border border-white/10 bg-slate-950/40 px-4 py-3 text-sm text-white outline-none ring-0 transition placeholder:text-slate-500 focus:border-amber-300/50"
              placeholder="Repeat your password"
              type="password"
            />
          </label>
        ) : (
          <button
            type="button"
            onClick={handleReset}
            disabled={resetBusy}
            className="text-sm font-medium text-amber-300 transition hover:text-amber-200 disabled:opacity-60"
          >
            {resetBusy ? "Sending reset link..." : "Forgot password?"}
          </button>
        )}

        {error ? (
          <div className="rounded-2xl border border-red-500/20 bg-red-500/10 px-4 py-3 text-sm text-red-200">
            {error}
          </div>
        ) : null}

        {success ? (
          <div className="rounded-2xl border border-emerald-500/20 bg-emerald-500/10 px-4 py-3 text-sm text-emerald-200">
            {success}
          </div>
        ) : null}

        <div className="flex flex-col gap-3 pt-2">
          <button
            type="button"
            onClick={handleSubmit}
            disabled={busy}
            className="rounded-full bg-amber-400 px-5 py-3 text-sm font-semibold text-slate-950 transition hover:bg-amber-300 disabled:cursor-not-allowed disabled:opacity-60"
          >
            {busy ? "Working..." : mode === "signup" ? "Create account" : "Sign in"}
          </button>
          <button
            type="button"
            onClick={handleGoogle}
            disabled={busy}
            className="rounded-full border border-white/15 bg-white/5 px-5 py-3 text-sm font-semibold text-white transition hover:bg-white/10 disabled:cursor-not-allowed disabled:opacity-60"
          >
            Continue with Google
          </button>
        </div>
      </div>
    </div>
  );
}
