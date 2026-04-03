"use client";

import { useEffect, useState, useCallback } from "react";
import { motion, AnimatePresence } from "framer-motion";
import { createClient } from "@/lib/supabase/client";
import { useRouter } from "next/navigation";
import {
  User,
  Mail,
  Lock,
  Trash2,
  LogOut,
  CreditCard,
  CheckCircle2,
  AlertTriangle,
  Copy,
  Share2,
  Zap,
  Clock,
  TrendingUp,
  ExternalLink,
  RefreshCw,
  ShieldCheck,
  ChevronRight,
  Loader2,
} from "lucide-react";
import Link from "next/link";

type Tab = "account" | "billing" | "affiliate";

type Plan = {
  id: string;
  name: string;
  sort_order: number;
  price_usd_cents: number;
  credit_limit: number;
  usage_limit_minutes: number;
  features: Record<string, boolean> | null;
};

function getInitials(name: string | null | undefined, email: string | null | undefined): string {
  if (name) {
    const parts = name.trim().split(" ");
    if (parts.length >= 2) return (parts[0][0] + parts[parts.length - 1][0]).toUpperCase();
    return parts[0].slice(0, 2).toUpperCase();
  }
  if (email) return email.slice(0, 2).toUpperCase();
  return "U";
}

function getAvatarGradient(initials: string) {
  const palette = [
    "from-amber-300 to-amber-500",
    "from-orange-300 to-orange-500",
    "from-yellow-300 to-orange-400",
    "from-ember-300 to-ember-500",
  ];
  const idx = (initials.charCodeAt(0) + (initials.charCodeAt(1) || 0)) % palette.length;
  return palette[idx];
}

export default function ProfilePage() {
  const [activeTab, setActiveTab] = useState<Tab>("account");
  const [userData, setUserData] = useState<any>(null);
  const [plans, setPlans] = useState<Plan[]>([]);
  const [subscription, setSubscription] = useState<any>(null);
  const [usage, setUsage] = useState<any>(null);
  const [loading, setLoading] = useState(true);

  const supabase = createClient();
  const router = useRouter();

  const fetchData = useCallback(async () => {
    setLoading(true);
    const { data: { user } } = await supabase.auth.getUser();

    const [
      { data: sub },
      { data: usageSummary },
      { data: plansData },
    ] = await Promise.all([
      supabase.from("user_subscriptions").select("plan_id,status,current_period_end,current_period_start,cancel_at_period_end").maybeSingle(),
      supabase.from("usage_summaries").select("total_minutes,total_requests,total_credits,period_start").order("period_start", { ascending: false }).limit(1).maybeSingle(),
      supabase.from("subscription_plans").select("id,name,sort_order,price_usd_cents,credit_limit,usage_limit_minutes,features").eq("is_active", true).order("sort_order"),
    ]);

    setUserData(user);
    setSubscription(sub);
    setUsage(usageSummary);
    setPlans((plansData as Plan[]) ?? []);
    setLoading(false);
  }, [supabase]);

  useEffect(() => {
    fetchData();
  }, [fetchData]);

  const showAffiliate = process.env.NEXT_PUBLIC_AFFILIATE_ENABLED === "true";
  const tabs: { id: Tab; label: string }[] = [
    { id: "account", label: "Your Account" },
    { id: "billing", label: "Billing" },
    ...(showAffiliate ? [{ id: "affiliate" as Tab, label: "Affiliate" }] : []),
  ];

  return (
    <motion.div
      initial={{ opacity: 0, y: 16 }}
      animate={{ opacity: 1, y: 0 }}
      transition={{ duration: 0.4, ease: [0.16, 1, 0.3, 1] }}
      className="space-y-8"
    >
      {/* Page header */}
      <div>
        <p className="text-[10px] font-black uppercase tracking-[0.3em] text-ember-400 mb-2">
          Settings
        </p>
        <h1 className="font-display text-3xl font-bold tracking-tight text-white md:text-4xl">
          Profile
        </h1>
      </div>

      {/* Tab bar */}
      <div className="flex items-center gap-1 border-b border-white/10 pb-0">
        {tabs.map((tab) => (
          <button
            key={tab.id}
            onClick={() => setActiveTab(tab.id)}
            className={`relative px-5 py-3 text-sm font-semibold transition-colors duration-200 ${
              activeTab === tab.id
                ? "text-white"
                : "text-slate-400 hover:text-slate-200"
            }`}
          >
            {tab.label}
            {activeTab === tab.id && (
              <motion.div
                layoutId="profile-tab-indicator"
                className="absolute bottom-0 left-0 right-0 h-[2px] bg-ember-400 rounded-full"
                transition={{ type: "spring", stiffness: 400, damping: 35 }}
              />
            )}
          </button>
        ))}
      </div>

      {/* Tab content */}
      <AnimatePresence mode="wait">
        {loading ? (
          <motion.div
            key="skeleton"
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            className="flex items-center justify-center py-24"
          >
            <Loader2 className="h-6 w-6 animate-spin text-slate-500" />
          </motion.div>
        ) : (
          <motion.div
            key={activeTab}
            initial={{ opacity: 0, x: 12 }}
            animate={{ opacity: 1, x: 0 }}
            exit={{ opacity: 0, x: -12 }}
            transition={{ duration: 0.25, ease: "easeOut" }}
          >
            {activeTab === "account" && (
              <AccountTab user={userData} supabase={supabase} router={router} />
            )}
            {activeTab === "billing" && (
              <BillingTab subscription={subscription} usage={usage} plans={plans} />
            )}
            {activeTab === "affiliate" && (
              <AffiliateTab user={userData} />
            )}
          </motion.div>
        )}
      </AnimatePresence>
    </motion.div>
  );
}

/* ─── Account Tab ─── */
function AccountTab({ user, supabase, router }: { user: any; supabase: any; router: any }) {
  const [name, setName] = useState(user?.user_metadata?.full_name ?? "");
  const [email] = useState(user?.email ?? "");
  const [saving, setSaving] = useState(false);
  const [saveSuccess, setSaveSuccess] = useState(false);
  const [changingPass, setChangingPass] = useState(false);
  const [passMsg, setPassMsg] = useState<{ type: "success" | "error"; text: string } | null>(null);
  const [deleteConfirm, setDeleteConfirm] = useState(false);

  const initials = getInitials(user?.user_metadata?.full_name, user?.email);
  const avatarGradient = getAvatarGradient(initials);

  const handleSave = async () => {
    setSaving(true);
    const { error } = await supabase.auth.updateUser({ data: { full_name: name } });
    setSaving(false);
    if (!error) {
      setSaveSuccess(true);
      setTimeout(() => setSaveSuccess(false), 2500);
    }
  };

  const handleChangePassword = async () => {
    setChangingPass(true);
    setPassMsg(null);
    const { error } = await supabase.auth.resetPasswordForEmail(email, {
      redirectTo: `${window.location.origin}/reset-password`,
    });
    setChangingPass(false);
    if (error) {
      setPassMsg({ type: "error", text: "Failed to send reset email. Try again." });
    } else {
      setPassMsg({ type: "success", text: "Password reset email sent! Check your inbox." });
    }
  };

  const handleSignOut = async () => {
    await supabase.auth.signOut();
    router.push("/");
    router.refresh();
  };

  return (
    <div className="grid gap-8 lg:grid-cols-[auto_1fr] max-w-3xl">
      {/* Avatar column */}
      <div className="flex flex-col items-center gap-4 lg:pt-2">
        <motion.div
          whileHover={{ scale: 1.04 }}
          transition={{ type: "spring", stiffness: 300, damping: 20 }}
          className={`relative h-24 w-24 rounded-full bg-gradient-to-br ${avatarGradient} flex items-center justify-center shadow-[0_0_32px_rgba(251,191,36,0.25)] cursor-pointer select-none`}
        >
          <span className="font-display text-3xl font-black text-slate-950">{initials}</span>
          <div className="absolute inset-0 rounded-full ring-1 ring-white/10" />
        </motion.div>
        <div className="text-center">
          <p className="text-sm font-semibold text-white">{user?.user_metadata?.full_name || "User"}</p>
          <p className="text-xs text-slate-400 mt-0.5">{user?.email}</p>
        </div>
      </div>

      {/* Form column */}
      <div className="space-y-6">
        {/* Name field */}
        <div className="space-y-2">
          <label className="text-xs font-semibold uppercase tracking-[0.12em] text-slate-400 flex items-center gap-2">
            <User className="h-3.5 w-3.5" />
            Name
          </label>
          <input
            type="text"
            value={name}
            onChange={(e) => setName(e.target.value)}
            className="w-full rounded-[1rem] border border-white/10 bg-white/[0.03] px-5 py-3.5 text-sm text-white placeholder-slate-500 outline-none transition-all duration-200 focus:border-ember-400/50 focus:bg-white/[0.05] focus:ring-2 focus:ring-ember-400/10"
            placeholder="Your full name"
          />
        </div>

        {/* Email field */}
        <div className="space-y-2">
          <label className="text-xs font-semibold uppercase tracking-[0.12em] text-slate-400 flex items-center gap-2">
            <Mail className="h-3.5 w-3.5" />
            Email
          </label>
          <div className="relative">
            <input
              type="email"
              value={email}
              readOnly
              className="w-full rounded-[1rem] border border-white/[0.06] bg-white/[0.02] px-5 py-3.5 text-sm text-slate-400 outline-none cursor-not-allowed"
            />
            <div className="absolute right-4 top-1/2 -translate-y-1/2">
              <ShieldCheck className="h-4 w-4 text-emerald-500" />
            </div>
          </div>
          <p className="text-[11px] text-slate-500">Email cannot be changed here. Contact support if needed.</p>
        </div>

        {/* Save button */}
        <motion.button
          onClick={handleSave}
          disabled={saving || saveSuccess}
          whileHover={{ scale: 1.01 }}
          whileTap={{ scale: 0.98 }}
          className={`flex h-11 w-full items-center justify-center gap-2 rounded-[1rem] font-bold text-sm transition-all ${
            saveSuccess
              ? "bg-emerald-500/20 border border-emerald-500/30 text-emerald-400"
              : "bg-ember-400/90 text-slate-950 hover:bg-ember-300 shadow-[0_0_20px_rgba(251,191,36,0.2)]"
          }`}
        >
          {saving ? (
            <Loader2 className="h-4 w-4 animate-spin" />
          ) : saveSuccess ? (
            <>
              <CheckCircle2 className="h-4 w-4" />
              Saved!
            </>
          ) : (
            "Save Changes"
          )}
        </motion.button>

        {/* Divider */}
        <div className="border-t border-white/[0.06]" />

        {/* Action links */}
        <div className="space-y-1">
          {/* Change Password */}
          <button
            onClick={handleChangePassword}
            disabled={changingPass}
            className="flex w-full items-center gap-3 rounded-xl px-4 py-3 text-sm text-slate-300 hover:bg-white/[0.04] hover:text-white transition-all group"
          >
            <div className="flex h-8 w-8 items-center justify-center rounded-lg border border-white/10 bg-white/[0.04] group-hover:border-white/20 transition-colors">
              {changingPass ? (
                <Loader2 className="h-3.5 w-3.5 animate-spin text-slate-400" />
              ) : (
                <Lock className="h-3.5 w-3.5 text-slate-400" />
              )}
            </div>
            <span className="font-medium">Change Password</span>
            <ChevronRight className="h-4 w-4 ml-auto text-slate-600 group-hover:text-slate-400 group-hover:translate-x-0.5 transition-all" />
          </button>
          <AnimatePresence>
            {passMsg && (
              <motion.p
                initial={{ opacity: 0, height: 0 }}
                animate={{ opacity: 1, height: "auto" }}
                exit={{ opacity: 0, height: 0 }}
                className={`px-4 text-xs py-1 ${passMsg.type === "success" ? "text-emerald-400" : "text-red-400"}`}
              >
                {passMsg.text}
              </motion.p>
            )}
          </AnimatePresence>

          {/* Delete Account */}
          {!deleteConfirm ? (
            <button
              onClick={() => setDeleteConfirm(true)}
              className="flex w-full items-center gap-3 rounded-xl px-4 py-3 text-sm text-red-400 hover:bg-red-500/[0.06] transition-all group"
            >
              <div className="flex h-8 w-8 items-center justify-center rounded-lg border border-red-500/20 bg-red-500/[0.05] group-hover:border-red-500/30 transition-colors">
                <Trash2 className="h-3.5 w-3.5" />
              </div>
              <span className="font-medium">Delete Account</span>
            </button>
          ) : (
            <motion.div
              initial={{ opacity: 0, scale: 0.97 }}
              animate={{ opacity: 1, scale: 1 }}
              className="flex items-center gap-2 rounded-xl border border-red-500/20 bg-red-500/[0.05] px-4 py-3"
            >
              <AlertTriangle className="h-4 w-4 text-red-400 shrink-0" />
              <p className="text-xs text-red-300 flex-1">This is permanent. Are you sure?</p>
              <button
                onClick={() => setDeleteConfirm(false)}
                className="text-xs text-slate-400 hover:text-white transition-colors px-2 py-1 rounded-lg hover:bg-white/5"
              >
                Cancel
              </button>
              <button className="text-xs font-bold text-red-400 hover:text-red-300 px-2 py-1 rounded-lg hover:bg-red-500/10 transition-colors">
                Confirm
              </button>
            </motion.div>
          )}

          {/* Log Out */}
          <button
            onClick={handleSignOut}
            className="flex w-full items-center gap-3 rounded-xl px-4 py-3 text-sm text-slate-300 hover:bg-white/[0.04] hover:text-white transition-all group"
          >
            <div className="flex h-8 w-8 items-center justify-center rounded-lg border border-white/10 bg-white/[0.04] group-hover:border-white/20 transition-colors">
              <LogOut className="h-3.5 w-3.5 text-slate-400" />
            </div>
            <span className="font-medium">Log Out</span>
          </button>
        </div>
      </div>
    </div>
  );
}

/* ─── Billing Tab ─── */
function BillingTab({
  subscription,
  usage,
  plans,
}: {
  subscription: any;
  usage: any;
  plans: Plan[];
}) {
  const currentPlan = plans.find((p) => p.id === (subscription?.plan_id ?? "free"));
  const minutesUsed = usage?.total_minutes ?? 0;
  const creditsUsed = Math.round(usage?.total_credits ?? 0);
  const minutesLimit = currentPlan?.usage_limit_minutes ?? 0;
  const creditsLimit = currentPlan?.credit_limit ?? 0;
  const minutesPct = minutesLimit > 0 ? Math.min((minutesUsed / minutesLimit) * 100, 100) : 0;
  const creditsPct = creditsLimit > 0 ? Math.min((creditsUsed / creditsLimit) * 100, 100) : 0;

  function formatDate(iso: string | undefined) {
    if (!iso) return "—";
    return new Date(iso).toLocaleDateString("en-US", { month: "long", day: "numeric", year: "numeric" });
  }

  return (
    <div className="space-y-6 max-w-3xl">
      {/* Current plan card */}
      <div className="rounded-[1.5rem] border border-white/10 bg-white/[0.02] p-7 space-y-6">
        <div className="flex items-start justify-between gap-4">
          <div>
            <p className="text-[10px] font-black uppercase tracking-[0.2em] text-slate-500 mb-1">Current Plan</p>
            <h2 className="text-2xl font-display font-bold text-white capitalize">
              {currentPlan?.name ?? "Free"}
            </h2>
            <p className="text-sm text-emerald-400 font-semibold mt-0.5 capitalize">
              {subscription?.status ?? "active"}
            </p>
          </div>
          <div className="flex flex-col items-end gap-3">
            <div className="rounded-full border border-ember-400/30 bg-ember-400/10 px-4 py-1.5 text-xs font-black uppercase tracking-widest text-ember-300">
              {currentPlan?.price_usd_cents
                ? `$${(currentPlan.price_usd_cents / 100).toFixed(2)}/mo`
                : "Free"}
            </div>
          </div>
        </div>

        {/* Usage bars */}
        <div className="grid gap-4 md:grid-cols-2">
          <UsageBar
            icon={<Clock className="h-3.5 w-3.5" />}
            label="Runtime Minutes"
            used={minutesUsed.toFixed(1)}
            total={minutesLimit}
            pct={minutesPct}
            color="ember"
          />
          <UsageBar
            icon={<Zap className="h-3.5 w-3.5" />}
            label="AI Credits"
            used={creditsUsed}
            total={creditsLimit}
            pct={creditsPct}
            color="cyan"
          />
        </div>

        {subscription?.current_period_end && (
          <p className="text-xs text-slate-500">
            Renews on{" "}
            <span className="text-slate-300 font-medium">{formatDate(subscription.current_period_end)}</span>
            {subscription.cancel_at_period_end && (
              <span className="ml-2 text-amber-400">(Cancels at period end)</span>
            )}
          </p>
        )}
      </div>

      {/* Available plans */}
      <div className="rounded-[1.5rem] border border-white/[0.06] bg-white/[0.01] p-7">
        <p className="text-[10px] font-black uppercase tracking-[0.2em] text-slate-500 mb-5">
          Available Plans
        </p>
        <div className="space-y-3">
          {plans.map((plan) => {
            const isCurrent = plan.id === (subscription?.plan_id ?? "free");
            return (
              <motion.div
                key={plan.id}
                whileHover={{ scale: 1.005 }}
                transition={{ type: "spring", stiffness: 300, damping: 25 }}
                className={`rounded-2xl border p-4 transition-colors ${
                  isCurrent
                    ? "border-ember-400/40 bg-ember-400/[0.05]"
                    : "border-white/10 bg-slate-950/30 hover:border-white/20"
                }`}
              >
                <div className="flex items-center justify-between gap-3">
                  <div className="flex items-center gap-3">
                    <h3 className="text-sm font-semibold capitalize text-white">{plan.name}</h3>
                    {isCurrent && (
                      <span className="rounded-full bg-ember-400/15 px-2 py-0.5 text-[10px] font-black uppercase tracking-[0.15em] text-ember-400">
                        Current
                      </span>
                    )}
                    <p className="text-xs text-slate-400 hidden sm:block">
                      {plan.credit_limit.toLocaleString()} credits · {plan.usage_limit_minutes} min/mo
                    </p>
                  </div>
                  <div className="flex items-center gap-3 shrink-0">
                    <p className="text-sm font-bold text-white">
                      {plan.price_usd_cents === 0 ? "Free" : `$${(plan.price_usd_cents / 100).toFixed(2)}/mo`}
                    </p>
                    {!isCurrent && (
                      <Link
                        href="/app/billing"
                        className="flex items-center gap-1 text-xs font-bold text-ember-400 hover:text-ember-300 transition-colors"
                      >
                        Upgrade <ExternalLink className="h-3 w-3" />
                      </Link>
                    )}
                  </div>
                </div>
              </motion.div>
            );
          })}
        </div>
      </div>

      {/* Manage billing CTA */}
      <div className="flex gap-3">
        <Link
          href="/app/billing"
          className="flex items-center gap-2 rounded-[1rem] border border-white/10 bg-white/[0.04] px-6 py-3 text-sm font-bold text-slate-200 hover:bg-white/[0.08] hover:text-white transition-all"
        >
          <CreditCard className="h-4 w-4" />
          Manage Billing Portal
        </Link>
      </div>
    </div>
  );
}

function UsageBar({ icon, label, used, total, pct, color }: {
  icon: React.ReactNode;
  label: string;
  used: string | number;
  total: number;
  pct: number;
  color: "ember" | "cyan";
}) {
  const barColor = color === "ember" ? "bg-ember-400" : "bg-cyan-400";
  const textColor = color === "ember" ? "text-ember-400" : "text-cyan-400";

  return (
    <div className="rounded-2xl border border-white/[0.06] bg-white/[0.02] p-5 space-y-3">
      <div className="flex items-center justify-between">
        <div className="flex items-center gap-2 text-slate-400">
          {icon}
          <span className="text-xs font-semibold">{label}</span>
        </div>
        <p className={`text-sm font-display font-bold ${textColor}`}>
          {used}<span className="text-slate-500 font-normal text-xs"> / {total}</span>
        </p>
      </div>
      <div className="h-1.5 w-full overflow-hidden rounded-full bg-white/[0.06]">
        <motion.div
          initial={{ scaleX: 0 }}
          animate={{ scaleX: pct / 100 }}
          transition={{ duration: 0.8, ease: [0.16, 1, 0.3, 1] }}
          style={{ transformOrigin: "left" }}
          className={`h-full rounded-full ${barColor} shadow-[0_0_8px_currentColor] opacity-90`}
        />
      </div>
    </div>
  );
}

/* ─── Affiliate Tab ─── */
function AffiliateTab({ user }: { user: any }) {
  const [copied, setCopied] = useState(false);
  const referralCode = user?.id
    ? `MF-${user.id.slice(0, 8).toUpperCase()}`
    : "MF-XXXXXXXX";
  const referralLink = `https://meetingflow.app/?ref=${referralCode}`;

  const handleCopy = () => {
    navigator.clipboard.writeText(referralLink);
    setCopied(true);
    setTimeout(() => setCopied(false), 2000);
  };

  const stats = [
    { label: "Referrals", value: "0", icon: <Share2 className="h-4 w-4" />, color: "text-ember-400" },
    { label: "Conversions", value: "0", icon: <CheckCircle2 className="h-4 w-4" />, color: "text-emerald-400" },
    { label: "Earnings", value: "$0.00", icon: <TrendingUp className="h-4 w-4" />, color: "text-cyan-400" },
  ];

  return (
    <div className="space-y-6 max-w-2xl">
      {/* Hero card */}
      <div className="relative overflow-hidden rounded-[1.75rem] border border-ember-400/20 bg-gradient-to-br from-ember-400/[0.08] to-ember-500/[0.03] p-8">
        <div className="absolute top-0 right-0 h-48 w-48 bg-ember-400/10 blur-3xl rounded-full translate-x-1/2 -translate-y-1/2" />
        <div className="relative">
          <div className="flex items-center gap-3 mb-4">
            <div className="h-10 w-10 rounded-2xl bg-ember-400/10 border border-ember-400/20 flex items-center justify-center">
              <Share2 className="h-5 w-5 text-ember-400" />
            </div>
            <div>
              <h2 className="text-lg font-display font-bold text-white">Refer & Earn</h2>
              <p className="text-xs text-slate-400">Earn rewards for every successful referral</p>
            </div>
          </div>
          <p className="text-sm text-slate-300 leading-relaxed">
            Share your unique link and earn{" "}
            <span className="text-ember-400 font-bold">20% commission</span>{" "}
            on every subscription your referrals start. Rewards are paid monthly.
          </p>
        </div>
      </div>

      {/* Stats row */}
      <div className="grid grid-cols-3 gap-4">
        {stats.map((stat) => (
          <div
            key={stat.label}
            className="rounded-2xl border border-white/[0.06] bg-white/[0.02] p-5 flex flex-col gap-3"
          >
            <div className={`${stat.color}`}>{stat.icon}</div>
            <div>
              <p className="text-2xl font-display font-bold text-white">{stat.value}</p>
              <p className="text-xs text-slate-500 mt-0.5">{stat.label}</p>
            </div>
          </div>
        ))}
      </div>

      {/* Referral link box */}
      <div className="space-y-3">
        <p className="text-xs font-semibold uppercase tracking-[0.12em] text-slate-400">Your Referral Link</p>
        <div className="flex items-center gap-2">
          <div className="flex-1 rounded-[1rem] border border-white/10 bg-white/[0.03] px-5 py-3.5 text-sm text-slate-300 font-mono select-all truncate">
            {referralLink}
          </div>
          <motion.button
            onClick={handleCopy}
            whileTap={{ scale: 0.94 }}
            className={`shrink-0 flex h-12 w-12 items-center justify-center rounded-[1rem] border transition-all duration-200 ${
              copied
                ? "border-emerald-400/30 bg-emerald-400/10 text-emerald-400"
                : "border-white/10 bg-white/[0.04] text-slate-400 hover:text-white hover:bg-white/[0.08] hover:border-white/20"
            }`}
          >
            {copied ? <CheckCircle2 className="h-4 w-4" /> : <Copy className="h-4 w-4" />}
          </motion.button>
        </div>
        <p className="text-xs text-slate-500">
          Your unique referral code: <span className="text-ember-400 font-bold font-mono">{referralCode}</span>
        </p>
      </div>

      {/* Coming soon notice */}
      <div className="flex items-center gap-3 rounded-2xl border border-amber-400/20 bg-amber-400/[0.05] px-5 py-4">
        <RefreshCw className="h-4 w-4 text-amber-400 shrink-0" />
        <p className="text-xs text-amber-200/80 leading-relaxed">
          Affiliate payouts and detailed analytics are coming soon. Your referral data is being tracked in the meantime.
        </p>
      </div>
    </div>
  );
}
