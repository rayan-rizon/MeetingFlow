"use client";

import { useMemo, useState } from "react";
import { useRouter, useSearchParams } from "next/navigation";
import { motion, AnimatePresence } from "framer-motion";
import {
  ArrowRight,
  CheckCircle2,
  Lock,
  LogIn,
  Mail,
  UserPlus,
  Eye,
  EyeOff,
} from "lucide-react";
import { createClient } from "@/lib/supabase/client";
import { absoluteUrl } from "@/lib/config";
import { normalizeNextPath } from "@/lib/safe-next";

const BRAND = "#f6a50d";

type Mode = "signin" | "signup";

function GoogleIcon() {
  return (
    <svg className="h-4 w-4 shrink-0" viewBox="0 0 24 24">
      <path d="M22.56 12.25c0-.78-.07-1.53-.2-2.25H12v4.26h5.92c-.26 1.37-1.04 2.53-2.21 3.31v2.77h3.57c2.08-1.92 3.28-4.74 3.28-8.09z" fill="#4285F4" />
      <path d="M12 23c2.97 0 5.46-.98 7.28-2.66l-3.57-2.77c-.98.66-2.23 1.06-3.71 1.06-2.86 0-5.29-1.93-6.16-4.53H2.18v2.84C3.99 20.53 7.7 23 12 23z" fill="#34A853" />
      <path d="M5.84 14.09c-.22-.66-.35-1.36-.35-2.09s.13-1.43.35-2.09V7.07H2.18C1.43 8.55 1 10.22 1 12s.43 3.45 1.18 4.93l2.85-2.22.81-.62z" fill="#FBBC05" />
      <path d="M12 5.38c1.62 0 3.06.56 4.21 1.64l3.15-3.15C17.45 2.09 14.97 1 12 1 7.7 1 3.99 3.47 2.18 7.07l3.66 2.84c.87-2.6 3.3-4.53 6.16-4.53z" fill="#EA4335" />
    </svg>
  );
}

function PasswordInput({
  value,
  onChange,
  placeholder,
}: {
  value: string;
  onChange: (v: string) => void;
  placeholder: string;
}) {
  const [show, setShow] = useState(false);
  return (
    <div className="relative group flex items-center gap-3 rounded-2xl border border-[#f6a50d]/15 bg-white/[0.03] px-4 py-3 transition-all duration-400 hover:border-[#f6a50d]/25 hover:bg-white/[0.05] focus-within:-translate-y-px focus-within:shadow-[0_4px_24px_rgba(246, 165, 13,0.14)]"
      style={{ borderColor: undefined }}
    >
      <Lock className="h-4 w-4 shrink-0 text-[#4b5563] transition-colors duration-400 group-focus-within:text-[#f6a50d]" />
      <input
        type={show ? "text" : "password"}
        value={value}
        onChange={(e) => onChange(e.target.value)}
        placeholder={placeholder}
        className="w-full bg-transparent text-sm text-white outline-none placeholder:text-[#3f4553]"
        style={{ caretColor: BRAND }}
      />
      <button
        type="button"
        onClick={() => setShow(!show)}
        className="shrink-0 text-[#4b5563] hover:text-white transition-colors"
        tabIndex={-1}
      >
        {show ? <EyeOff size={15} /> : <Eye size={15} />}
      </button>
    </div>
  );
}

export function AuthForm() {
  const searchParams = useSearchParams();
  const router = useRouter();
  const supabase = useMemo(() => createClient(), []);
  const requestedPlan = searchParams.get("plan");
  const next = normalizeNextPath(searchParams.get("next"));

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
      if (!fullName.trim()) { setError("Full name is required."); return; }
      if (password.length < 8) { setError("Password must be at least 8 characters."); return; }
      if (password !== confirmPassword) { setError("Passwords do not match."); return; }
    }

    setBusy(true);
    try {
      if (mode === "signup") {
        const { data, error: signUpError } = await supabase.auth.signUp({
          email,
          password,
          options: {
            data: { full_name: fullName },
            emailRedirectTo: absoluteUrl(`/auth/callback?next=${encodeURIComponent(next)}`),
          },
        });
        if (signUpError) throw signUpError;
        if (data.session) { router.push(next); router.refresh(); return; }
        setSuccess("Account created! Check your email to verify your sign-in link.");
      } else {
        const { error: signInError } = await supabase.auth.signInWithPassword({ email, password });
        if (signInError) throw signInError;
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
    setBusy(true);
    const redirectTo = absoluteUrl(
      `/auth/callback?next=${encodeURIComponent(next)}${requestedPlan ? `&plan=${encodeURIComponent(requestedPlan)}` : ""}`
    );
    const { error: oauthError } = await supabase.auth.signInWithOAuth({
      provider: "google",
      options: { redirectTo },
    });
    if (oauthError) { setBusy(false); setError(oauthError.message); }
  }

  async function handleReset() {
    setError(null);
    setSuccess(null);
    if (!email) { setError("Enter your email before requesting a reset."); return; }
    setResetBusy(true);
    try {
      const { error: resetError } = await supabase.auth.resetPasswordForEmail(email, {
        redirectTo: absoluteUrl("/auth/callback?next=/reset-password"),
      });
      if (resetError) throw resetError;
      setSuccess("Password reset email sent. Check your inbox.");
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Could not send reset email.");
    } finally {
      setResetBusy(false);
    }
  }

  return (
    <div
      className="h-full flex flex-col justify-center rounded-[28px] border border-white/[0.085] bg-[#111213]/95 p-7 shadow-[0_32px_90px_rgba(0,0,0,0.55)] backdrop-blur-2xl"
      style={{ boxShadow: `0 32px 90px rgba(0,0,0,0.55), 0 0 0 1px rgba(255,255,255,0.05)` }}
    >
      {/* ── Mode tabs ──────────────────────────────────── */}
      <div className="relative mb-7 inline-flex w-full rounded-2xl border border-white/[0.07] bg-white/[0.03] p-1.5 gap-1">
        {/* Animated sliding background */}
        <motion.div
          layoutId="tab-bg"
          className="absolute top-1.5 bottom-1.5 rounded-xl"
          style={{
            background: `linear-gradient(135deg, ${BRAND}, #c47f06)`,
            left: mode === "signin" ? "6px" : "calc(50% + 2px)",
            right: mode === "signin" ? "calc(50% + 2px)" : "6px",
            width: "calc(50% - 8px)",
          }}
          transition={{ type: "spring", stiffness: 400, damping: 30 }}
        />
        {(["signin", "signup"] as Mode[]).map((m) => (
          <button
            key={m}
            type="button"
            onClick={() => { setMode(m); setError(null); setSuccess(null); }}
            className={`relative z-10 flex-1 rounded-xl py-2.5 text-sm font-semibold transition-colors duration-200 ${
              mode === m ? "text-black" : "text-[#5d6475] hover:text-white"
            }`}
          >
            {m === "signin" ? "Sign In" : "Create Account"}
          </button>
        ))}
      </div>

      <motion.div layout initial={false} className="flex flex-col gap-5">
        {/* Heading */}
        <motion.div layout="position" initial={false}>
          <p
            className="mb-1 text-[10px] font-bold uppercase tracking-[0.26em]"
            style={{ color: BRAND }}
          >
            {mode === "signup" ? "Get started" : "Welcome back"}
          </p>
          <motion.h2
            layout="position" initial={false}
            className="text-2xl font-bold tracking-tight text-white"
            style={{ fontFamily: "var(--font-display)" }}
          >
            {mode === "signup" ? "Create your account" : "Access Meeting Flow"}
          </motion.h2>
          <motion.p layout="position" initial={false} className="mt-1.5 text-sm text-[#6b7280]">
            {mode === "signup"
              ? "Unlock automated transcription, AI answers, and meeting insights."
              : "Sign in to sync your notes and manage your workspace."}
          </motion.p>
        </motion.div>

        {/* Google OAuth */}
        <motion.button
          layout="position" initial={false}
          type="button"
          onClick={handleGoogle}
          disabled={busy}
          whileHover={{ y: -1, boxShadow: "0 8px 20px -4px rgba(255,255,255,0.06)" }}
          whileTap={{ scale: 0.99 }}
          className="group inline-flex w-full items-center justify-center gap-3 rounded-2xl border border-[#f6a50d]/20 bg-white/[0.03] px-5 py-3 text-sm font-semibold text-white transition-all duration-200 hover:border-[#f6a50d]/30 hover:bg-white/[0.06] disabled:cursor-not-allowed disabled:opacity-50"
        >
          <GoogleIcon />
          Continue with Google
          <ArrowRight className="h-3.5 w-3.5 text-[#4b5563] transition-transform duration-200 group-hover:translate-x-0.5" />
        </motion.button>

        {/* Divider */}
        <motion.div layout="position" initial={false} className="flex items-center gap-3 text-[10px] font-semibold uppercase tracking-[0.22em] text-[#3f4553]">
          <span className="h-px flex-1 bg-white/[0.07]" />
          <span>or email</span>
          <span className="h-px flex-1 bg-white/[0.07]" />
        </motion.div>

        {/* Full name (signup only) */}
        <AnimatePresence>
          {mode === "signup" && (
            <motion.div
              layout="position"
              initial={{ opacity: 0, height: 0, overflow: "hidden" }}
              animate={{ opacity: 1, height: "auto", overflow: "visible" }}
              exit={{ opacity: 0, height: 0, overflow: "hidden" }}
              transition={{ duration: 0.28, ease: [0.04, 0.62, 0.23, 0.98] }}
            >
              <label className="mb-2 block text-xs font-semibold text-[#8b8f9a]">Full name</label>
              <div className="group flex items-center gap-3 rounded-2xl border border-[#f6a50d]/15 bg-white/[0.03] px-4 py-3 transition-all duration-300 hover:border-[#f6a50d]/25 hover:bg-white/[0.05] focus-within:-translate-y-px focus-within:shadow-[0_4px_24px_rgba(246, 165, 13,0.14)]">
                <UserPlus className="h-4 w-4 shrink-0 text-[#4b5563] transition-colors duration-300 group-focus-within:text-[#f6a50d]" />
                <input
                  value={fullName}
                  onChange={(e) => setFullName(e.target.value)}
                  className="w-full bg-transparent text-sm text-white outline-none placeholder:text-[#3f4553]"
                  placeholder="Alex Morgan"
                  style={{ caretColor: BRAND }}
                />
              </div>
            </motion.div>
          )}
        </AnimatePresence>

        {/* Email */}
        <motion.div layout="position" initial={false}>
          <label className="mb-2 block text-xs font-semibold text-[#8b8f9a]">Email address</label>
          <div className="group flex items-center gap-3 rounded-2xl border border-[#f6a50d]/15 bg-white/[0.03] px-4 py-3 transition-all duration-300 hover:border-[#f6a50d]/25 hover:bg-white/[0.05] focus-within:-translate-y-px focus-within:shadow-[0_4px_24px_rgba(246, 165, 13,0.14)]">
            <Mail className="h-4 w-4 shrink-0 text-[#4b5563] transition-colors duration-300 group-focus-within:text-[#f6a50d]" />
            <input
              type="email"
              value={email}
              onChange={(e) => setEmail(e.target.value)}
              className="w-full bg-transparent text-sm text-white outline-none placeholder:text-[#3f4553]"
              placeholder="name@company.com"
              style={{ caretColor: BRAND }}
            />
          </div>
        </motion.div>

        {/* Password */}
        <motion.div layout="position" initial={false}>
          <div className="mb-2 flex items-center justify-between">
            <label className="text-xs font-semibold text-[#8b8f9a]">Password</label>
            {mode === "signin" && (
              <button
                type="button"
                onClick={handleReset}
                disabled={resetBusy}
                className="text-[10px] font-bold uppercase tracking-[0.14em] transition-colors disabled:opacity-50"
                style={{ color: BRAND }}
              >
                {resetBusy ? "Sending…" : "Forgot password?"}
              </button>
            )}
          </div>
          <PasswordInput
            value={password}
            onChange={setPassword}
            placeholder={mode === "signup" ? "Min. 8 characters" : "Enter your password"}
          />
        </motion.div>

        {/* Confirm password (signup) */}
        <AnimatePresence>
          {mode === "signup" && (
            <motion.div
              layout="position"
              initial={{ opacity: 0, height: 0, overflow: "hidden" }}
              animate={{ opacity: 1, height: "auto", overflow: "visible" }}
              exit={{ opacity: 0, height: 0, overflow: "hidden" }}
              transition={{ duration: 0.28, ease: [0.04, 0.62, 0.23, 0.98] }}
            >
              <label className="mb-2 block text-xs font-semibold text-[#8b8f9a]">Confirm password</label>
              <PasswordInput
                value={confirmPassword}
                onChange={setConfirmPassword}
                placeholder="Repeat your password"
              />
            </motion.div>
          )}
        </AnimatePresence>

        {/* Error / success */}
        <AnimatePresence>
          {error && (
            <motion.div
              key="error"
              layout="position"
              initial={{ opacity: 0, y: -6 }}
              animate={{ opacity: 1, y: 0 }}
              exit={{ opacity: 0, y: -6 }}
              className="flex items-center gap-2.5 rounded-2xl border border-red-500/20 bg-red-500/[0.08] px-4 py-3 text-sm text-red-300"
            >
              <span className="shrink-0">⚠️</span>
              {error}
            </motion.div>
          )}
          {success && (
            <motion.div
              key="success"
              layout="position"
              initial={{ opacity: 0, y: -6 }}
              animate={{ opacity: 1, y: 0 }}
              exit={{ opacity: 0, y: -6 }}
              className="flex items-center gap-2.5 rounded-2xl border border-emerald-500/20 bg-emerald-500/[0.08] px-4 py-3 text-sm text-emerald-300"
            >
              <CheckCircle2 size={15} className="shrink-0" />
              {success}
            </motion.div>
          )}
        </AnimatePresence>

        {/* Submit */}
        <motion.div layout="position" initial={false} className="pt-1">
          <motion.button
            type="button"
            onClick={handleSubmit}
            disabled={busy}
            whileHover={{ y: -2, scale: 1.01, boxShadow: `0 14px 36px -6px ${BRAND}50` }}
            whileTap={{ scale: 0.99 }}
            className="group relative w-full overflow-hidden rounded-2xl px-5 py-3.5 text-sm font-bold text-black transition-all disabled:cursor-not-allowed disabled:opacity-50"
            style={{
              background: `linear-gradient(135deg, ${BRAND} 0%, #c47f06 100%)`,
              boxShadow: `0 8px 28px -6px ${BRAND}40`,
            }}
          >
            {/* Sheen */}
            <div className="absolute inset-0 bg-gradient-to-r from-white/0 via-white/20 to-white/0 -translate-x-full group-hover:translate-x-full transition-transform duration-700" />
            <span className="relative flex items-center justify-center gap-2">
              {busy ? (
                <>
                  <span className="h-4 w-4 rounded-full border-2 border-black/30 border-t-black animate-spin" />
                  Working…
                </>
              ) : (
                <>
                  {mode === "signup" ? (
                    <UserPlus className="h-4 w-4 transition-transform group-hover:scale-110" />
                  ) : (
                    <LogIn className="h-4 w-4 transition-transform group-hover:translate-x-0.5" />
                  )}
                  {mode === "signup" ? "Create account" : "Enter workspace"}
                  <ArrowRight className="h-3.5 w-3.5 ml-0.5 transition-transform duration-300 group-hover:translate-x-0.5" />
                </>
              )}
            </span>
          </motion.button>
        </motion.div>

        {/* Switch mode */}
        <motion.p layout="position" initial={false} className="text-center text-xs text-[#5d6475]">
          {mode === "signup" ? "Already have an account? " : "Need an account? "}
          <button
            type="button"
            onClick={() => { setMode(mode === "signup" ? "signin" : "signup"); setError(null); setSuccess(null); }}
            className="font-bold transition-colors hover:brightness-125"
            style={{ color: BRAND }}
          >
            {mode === "signup" ? "Sign in instead" : "Create one free"}
          </button>
        </motion.p>
      </motion.div>
    </div>
  );
}
