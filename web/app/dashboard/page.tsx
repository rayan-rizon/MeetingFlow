"use client";

import Link from "next/link";
import { motion } from "framer-motion";
import { 
  User, 
  Download, 
  ArrowUpRight, 
  Zap, 
  Clock,
  ShieldCheck
} from "lucide-react";
import { useEffect, useMemo, useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { appConfig } from "@/lib/config";
import { DashboardSkeleton } from "@/components/app/dashboard-skeleton";
import type { User as SupabaseUser } from "@supabase/supabase-js";

type RecentSession = {
  id: string;
  meeting_type: string | null;
  question_count: number | null;
  duration_minutes: number | null;
  ended_at: string | null;
  created_at: string | null;
};

type Subscription = {
  plan_id: string;
  status: string | null;
  current_period_end: string | null;
};

type Usage = {
  total_minutes: number | null;
  total_requests: number | null;
  total_credits: number | null;
};

type Plan = {
  id: string;
  name: string;
  sort_order: number;
  price_usd_cents: number;
  credit_limit: number;
  usage_limit_minutes: number;
  features: Record<string, unknown> | null;
};

type DashboardData = {
  user: SupabaseUser | null;
  subscription: Subscription | null;
  usage: Usage | null;
  recentSessions: RecentSession[];
  plans: Plan[];
};

function formatSessionDate(value: string | null | undefined): string {
  if (!value) return "Recent";
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return "Recent";
  return date.toLocaleDateString("en-US", { month: "short", day: "numeric" });
}

export default function AppHomePage() {
  const [data, setData] = useState<DashboardData | null>(null);
  const [loading, setLoading] = useState(true);
  const supabase = useMemo(() => createClient(), []);

  useEffect(() => {
    let cancelled = false;

    async function fetchData() {
      try {
        const {
          data: { user },
        } = await supabase.auth.getUser();

        const [{ data: subscription }, { data: usage }, { data: recentSessions }, { data: plans }] =
          await Promise.all([
            supabase
              .from("user_subscriptions")
              .select("plan_id,status,current_period_end")
              .maybeSingle(),
            supabase
              .from("usage_summaries")
              .select("total_minutes,total_requests,total_credits")
              .order("period_start", { ascending: false })
              .limit(1)
              .maybeSingle(),
            supabase
              .from("user_sessions")
              .select("id,meeting_type,question_count,duration_minutes,ended_at,created_at")
              .order("ended_at", { ascending: false })
              .limit(5),
            supabase
              .from("subscription_plans")
              .select("id,name,sort_order,price_usd_cents,credit_limit,usage_limit_minutes,features")
              .eq("is_active", true)
              .order("sort_order"),
          ]);

        if (!cancelled) {
          setData({
            user,
            subscription,
            usage,
            recentSessions: recentSessions ?? [],
            plans: plans ?? [],
          });
        }
      } catch {
        if (!cancelled) {
          setData({
            user: null,
            subscription: null,
            usage: null,
            recentSessions: [],
            plans: [],
          });
        }
      } finally {
        if (!cancelled) {
          setLoading(false);
        }
      }
    }

    fetchData();

    return () => {
      cancelled = true;
    };
  }, [supabase]);

  if (loading) {
    return <DashboardSkeleton />;
  }

  const { user, subscription, usage, recentSessions, plans } = data ?? {
    user: null,
    subscription: null,
    usage: null,
    recentSessions: [],
    plans: [],
  };
  const recentSessionList: RecentSession[] = Array.isArray(recentSessions) ? recentSessions : [];
  const currentPlan = Array.isArray(plans)
    ? plans.find((plan: Plan) => plan.id === (subscription?.plan_id ?? "free"))
    : null;
  const minutesUsed = usage?.total_minutes ?? 0;
  const creditsUsed = usage?.total_credits ?? 0;
  const minutesLimit = currentPlan?.usage_limit_minutes ?? 0;
  const creditsLimit = currentPlan?.credit_limit ?? 0;
  const minutesPct = minutesLimit > 0 ? Math.min((minutesUsed / minutesLimit) * 100, 100) : 0;
  const creditsPct = creditsLimit > 0 ? Math.min((creditsUsed / creditsLimit) * 100, 100) : 0;

  const container = {
    hidden: { opacity: 0 },
    show: {
      opacity: 1,
      transition: {
        staggerChildren: 0.1
      }
    }
  };

  const item = {
    hidden: { y: 20, opacity: 0 },
    show: { y: 0, opacity: 1 }
  };

  return (
    <motion.div 
      variants={container}
      initial="hidden"
      animate="show"
      className="space-y-10"
    >
      {/* Welcome Header */}
      <motion.div variants={item} className="flex flex-col md:flex-row md:items-end justify-between gap-6">
        <div>
          <h2 className="text-3xl font-display font-medium text-white tracking-tight">
             Welcome back, <span className="font-bold text-ember-400">{user?.user_metadata?.full_name?.split(' ')[0] || "User"}</span>
          </h2>
          <p className="mt-2 text-slate-400">Here&apos;s your intelligence snapshot for Meeting Flow.</p>
        </div>
        <Link
          href="/dashboard/billing"
          className="group flex items-center gap-2 text-[10px] font-black text-ember-400 hover:text-ember-300 transition-colors uppercase tracking-[0.2em]"
        >
          Upgrade Plan <ArrowUpRight className="h-3 w-3 group-hover:translate-x-0.5 group-hover:-translate-y-0.5 transition-transform" />
        </Link>
      </motion.div>

      <div className="grid gap-8 lg:grid-cols-[1fr_350px]">
        <div className="space-y-8">
          {/* Main Account Card */}
          <motion.div variants={item} className="group relative rounded-3xl border border-white/10 bg-white/[0.02] p-8 overflow-hidden">
            <div className="absolute top-0 right-0 h-32 w-32 bg-ember-500/5 blur-3xl rounded-full -translate-y-1/2 translate-x-1/2" />
            
            <div className="flex items-start justify-between">
               <div className="flex items-center gap-5">
                  <div className="h-16 w-16 rounded-[1.25rem] bg-gradient-to-br from-[#f6a50d] to-[#c47f06] flex items-center justify-center shadow-lg text-slate-950">
                    <User className="h-8 w-8" />
                  </div>
                  <div>
                    <h2 className="text-2xl font-display font-bold text-white tracking-tight">{user?.user_metadata?.full_name || user?.email}</h2>
                    <p className="text-slate-400 text-sm mt-0.5">{user?.email}</p>
                  </div>
               </div>
               <div className="px-3 py-1 rounded-full bg-white/5 border border-white/10 text-[10px] uppercase font-black tracking-widest text-slate-400">
                  Verified
               </div>
            </div>

            <div className="mt-8 grid gap-4 md:grid-cols-2">
                {/* Usage Stats Card - Consolidated */}
                <div className="rounded-[1.5rem] border border-white/5 bg-white/[0.02] p-6 flex flex-col justify-between hover:bg-white/[0.04] transition-colors group">
                   <div className="flex items-start justify-between gap-4 mb-6">
                     <div>
                       <p className="text-[10px] uppercase font-black tracking-[0.2em] text-slate-500 mb-2 flex items-center gap-2">
                         <ShieldCheck className="h-3 w-3 text-cyan-400" />
                         Usage Statistics
                       </p>
                       <p className="text-2xl font-display font-medium text-white tracking-tight capitalize">
                         {currentPlan?.name || subscription?.plan_id || "Free Tier"}
                       </p>
                       <p className="text-xs text-slate-400 mt-1">{subscription?.plan_id === "unlimited" ? "Premium" : (subscription?.plan_id || "Free Tier")} Plan</p>
                     </div>
                     <div className="px-3 py-1 rounded-full bg-white/5 border border-white/10 text-[10px] uppercase font-black tracking-widest text-slate-400">
                       Live
                     </div>
                   </div>

                   <div className="grid gap-3">
                     <UsageProgress
                       icon={<Clock className="h-3 w-3 text-ember-400" />}
                       label="Runtime Minutes"
                       used={`${Number(minutesUsed).toFixed(1)}m`}
                       total={minutesLimit || 0}
                       pct={minutesPct}
                       color="ember"
                     />
                     <UsageProgress
                       icon={<Zap className="h-3 w-3 text-cyan-400" />}
                       label="AI Credits"
                       used={creditsUsed}
                       total={creditsLimit || 0}
                       pct={creditsPct}
                       color="cyan"
                     />
                   </div>

                   <div className="mt-6 pt-5 border-t border-white/10 flex items-center justify-between">
                     <p className="text-xs text-slate-500 font-medium">
                       Resets monthly
                     </p>
                     <Link href="/dashboard/billing" className="text-xs font-bold text-ember-400 hover:text-ember-300 transition-colors uppercase tracking-widest">
                       Manage Billing →
                     </Link>
                   </div>
                </div>

                {/* Quick Actions Card - Minimal */}
                <div className="rounded-[1.5rem] border border-white/5 bg-white/[0.02] p-6 flex flex-col justify-between hover:bg-white/[0.04] transition-colors group">
                   <div>
                     <p className="text-[10px] uppercase font-black tracking-[0.2em] text-slate-500 mb-4 flex items-center gap-2">
                        <Zap className="h-3 w-3 text-[#f6a50d]" />
                        Quick Start
                     </p>
                   </div>
                   <div className="space-y-3">
                     <Link href="/dashboard/setup" className="flex items-center gap-3 rounded-xl bg-gradient-to-r from-[#f6a50d] to-[#c47f06] hover:from-[#ffd9a0] hover:to-[#f6a50d] p-4 transition-all group/action">
                        <div className="h-10 w-10 rounded-xl bg-slate-950/20 flex items-center justify-center">
                          <Zap className="h-5 w-5 text-slate-950" />
                        </div>
                        <div className="flex-1">
                          <span className="text-sm font-bold text-slate-950">Start New Meeting</span>
                          <p className="text-xs text-slate-800/70">Begin an interview session</p>
                        </div>
                        <ArrowUpRight className="h-5 w-5 text-slate-950/60 group-hover/action:text-slate-950 transition-colors" />
                     </Link>
                     <div className="grid grid-cols-2 gap-3">
                       <Link href="/dashboard/profile" className="flex flex-col items-center justify-center rounded-xl border border-white/10 bg-white/[0.03] p-4 hover:bg-white/[0.06] transition-colors">
                          <User className="h-5 w-5 text-slate-400 mb-2" />
                          <span className="text-xs font-semibold text-slate-300">Profile</span>
                       </Link>
                       <Link href="/dashboard/billing" className="flex flex-col items-center justify-center rounded-xl border border-white/10 bg-white/[0.03] p-4 hover:bg-white/[0.06] transition-colors">
                          <ShieldCheck className="h-5 w-5 text-slate-400 mb-2" />
                          <span className="text-xs font-semibold text-slate-300">Billing</span>
                       </Link>
                     </div>
                   </div>
                </div>
             </div>
           </motion.div>

          {/* Quick Tools */}
          <div className="grid gap-6 md:grid-cols-2">
             <motion.div variants={item} className="rounded-3xl border border-white/5 bg-white/[0.01] p-8 flex flex-col justify-between hover:bg-white/[0.03] transition-colors group">
                <div>
                  <div className="h-12 w-12 rounded-2xl bg-white/5 border border-white/10 flex items-center justify-center mb-6 text-slate-300 group-hover:scale-110 transition-transform">
                    <Download className="h-6 w-6" />
                  </div>
                  <h3 className="text-2xl font-display font-semibold text-white mb-2 tracking-tight">Desktop Apps</h3>
                  <p className="text-slate-400 text-sm leading-relaxed">Download the Meeting Flow runtime for your operating system.</p>
                </div>
                <div className="mt-8 flex flex-wrap gap-3">
                  <a href={appConfig.downloads.mac} className="flex h-11 items-center px-6 rounded-xl bg-white text-slate-950 font-bold text-sm hover:bg-slate-200 transition-colors shadow-[0_0_15px_rgba(255,255,255,0.1)]">macOS</a>
                  <a href={appConfig.downloads.windows} className="flex h-11 items-center px-6 rounded-xl border border-white/15 text-slate-200 font-bold text-sm hover:bg-white/10 transition-colors">Windows</a>
                </div>
             </motion.div>

             <motion.div variants={item} className="rounded-3xl border border-white/5 bg-white/[0.01] hover:bg-white/[0.03] p-8 flex flex-col justify-between transition-colors group">
                <div>
                  <div className="h-12 w-12 rounded-2xl bg-white/5 border border-white/10 flex items-center justify-center mb-6 text-slate-300 group-hover:scale-110 transition-transform">
                    <Zap className="h-6 w-6" />
                  </div>
                  <h3 className="text-2xl font-display text-white font-semibold mb-2 tracking-tight">Getting Started</h3>
                  <p className="text-slate-400 text-sm leading-relaxed">Learn how to configure your first meeting and generate live insights.</p>
                </div>
                <div className="mt-8">
                  <button className="flex h-12 w-full items-center justify-center rounded-2xl bg-white text-slate-950 hover:bg-slate-200 font-bold text-sm shadow-[0_0_15px_rgba(255,255,255,0.1)] transition-all active:scale-95">Open Tutorial</button>
                </div>
             </motion.div>
          </div>
        </div>

         {/* Usage Aside - Simplified */}
         <aside className="space-y-6">
           <motion.div variants={item} className="rounded-3xl border border-white/10 bg-white/[0.02] p-6">
             <h4 className="text-[10px] font-black uppercase tracking-[0.2em] text-slate-500 mb-4">Recent Sessions</h4>
             <div className="space-y-3">
               {recentSessionList.length === 0 ? (
                 <p className="text-xs text-slate-500 leading-relaxed">No sessions yet. Finish your first meeting to see summaries here.</p>
               ) : (
                 recentSessionList.map((session) => (
                   <div key={session.id} className="rounded-xl border border-white/5 bg-white/[0.02] px-3 py-2.5">
                     <p className="text-xs text-slate-300 leading-relaxed">
                       <span className="text-slate-500">{formatSessionDate(session.ended_at ?? session.created_at)}</span>
                       {" · "}
                       <span>{session.meeting_type || "General"}</span>
                       {" · "}
                       <span>{session.question_count ?? 0} questions</span>
                       {" · "}
                       <span>{session.duration_minutes ?? 0} min</span>
                     </p>
                   </div>
                 ))
               )}
             </div>
           </motion.div>

           {/* Offer Card with Countdown */}
           <OfferCard />
         </aside>
      </div>
    </motion.div>
  );
}

function OfferCard() {
  const [timeLeft, setTimeLeft] = useState({ hours: 9, minutes: 16, seconds: 12 });

  useEffect(() => {
    const timer = setInterval(() => {
      setTimeLeft(prev => {
        let { hours, minutes, seconds } = prev;
        seconds--;
        if (seconds < 0) {
          seconds = 59;
          minutes--;
          if (minutes < 0) {
            minutes = 59;
            hours--;
            if (hours < 0) {
              hours = 23;
              minutes = 59;
              seconds = 59;
            }
          }
        }
        return { hours, minutes, seconds };
      });
    }, 1000);
    return () => clearInterval(timer);
  }, []);

  const pad = (n: number) => n.toString().padStart(2, '0');

  return (
    <motion.div 
      variants={{
        hidden: { y: 20, opacity: 0 },
        show: { y: 0, opacity: 1 }
      }}
      className="rounded-3xl border border-[#f6a50d]/20 bg-gradient-to-br from-[#f6a50d]/10 to-[#c47f06]/5 p-6 overflow-hidden relative"
    >
      {/* Background glow */}
      <div className="absolute -top-10 -right-10 w-32 h-32 bg-ember-500/20 blur-3xl rounded-full" />
      
      <div className="relative">
        <p className="text-center text-sm font-medium text-white mb-4">
          Get <span className="text-ember-400 font-bold text-lg">10%</span> off on
        </p>
        
        <div className="flex items-center gap-3 mb-6">
          <div className="h-12 w-12 rounded-2xl bg-gradient-to-br from-[#f6a50d] to-[#c47f06] flex items-center justify-center shadow-lg">
            <Zap className="h-6 w-6 text-slate-950" />
          </div>
          <div>
            <h4 className="text-lg font-display font-bold text-white">Meeting Flow Pro</h4>
            <p className="text-xs text-slate-400">Limited time offer</p>
          </div>
        </div>

        {/* Countdown */}
        <div className="flex items-center justify-center gap-2 mb-5">
          <div className="text-center">
            <div className="text-2xl font-display font-bold text-white">{pad(timeLeft.hours)}</div>
            <div className="text-[10px] uppercase tracking-wider text-slate-500">Hours</div>
          </div>
          <div className="text-xl font-bold text-ember-400">:</div>
          <div className="text-center">
            <div className="text-2xl font-display font-bold text-white">{pad(timeLeft.minutes)}</div>
            <div className="text-[10px] uppercase tracking-wider text-slate-500">Mins</div>
          </div>
          <div className="text-xl font-bold text-ember-400">:</div>
          <div className="text-center">
            <div className="text-2xl font-display font-bold text-white">{pad(timeLeft.seconds)}</div>
            <div className="text-[10px] uppercase tracking-wider text-slate-500">Sec</div>
          </div>
        </div>

        <Link 
          href="/dashboard/billing"
          className="flex items-center justify-center gap-2 w-full rounded-2xl bg-gradient-to-r from-[#f6a50d] to-[#c47f06] hover:from-[#ffd9a0] hover:to-[#f6a50d] px-6 py-3.5 text-sm font-bold text-slate-950 transition-all shadow-[0_0_20px_rgba(246, 165, 13,0.3)] hover:shadow-[0_0_30px_rgba(246, 165, 13,0.5)]"
        >
          <Zap className="h-4 w-4" />
          Upgrade to Pro
        </Link>
      </div>
    </motion.div>
  );
}

function UsageProgress({
  icon,
  label,
  used,
  total,
  pct,
  color,
}: {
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
      <div className="flex items-center justify-between gap-3">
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
