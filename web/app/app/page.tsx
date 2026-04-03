"use client";

import Link from "next/link";
import { motion } from "framer-motion";
import { 
  User, 
  CreditCard, 
  Settings, 
  Download, 
  ArrowUpRight, 
  Zap, 
  Cpu, 
  Clock,
  ExternalLink,
  ChevronRight,
  ShieldCheck,
  LayoutDashboard
} from "lucide-react";
import { useEffect, useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { appConfig } from "@/lib/config";
import { cn } from "@/lib/utils";

type RecentSession = {
  id: string;
  meeting_type: string | null;
  question_count: number | null;
  duration_minutes: number | null;
  ended_at: string | null;
  created_at: string | null;
};

function formatSessionDate(value: string | null | undefined): string {
  if (!value) return "Recent";
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return "Recent";
  return date.toLocaleDateString("en-US", { month: "short", day: "numeric" });
}

export default function AppHomePage() {
  const [data, setData] = useState<any>(null);
  const [loading, setLoading] = useState(true);
  const supabase = createClient();

  useEffect(() => {
    async function fetchData() {
      const { data: { user } } = await supabase.auth.getUser();
      
      const [
        { data: subscription }, 
        { data: usage }, 
        { data: setupProfile },
        { data: recentSessions }
      ] = await Promise.all([
        supabase
          .from("user_subscriptions")
          .select("plan_id,status,current_period_end")
          .single(),
        supabase
          .from("usage_summaries")
          .select("total_minutes,total_requests,total_credits")
          .order("period_start", { ascending: false })
          .limit(1)
          .maybeSingle(),
        supabase
          .from("user_setup_profiles")
          .select("role,company_name,meeting_type,updated_at")
          .maybeSingle(),
        supabase
          .from("user_sessions")
          .select("id,meeting_type,question_count,duration_minutes,ended_at,created_at")
          .order("ended_at", { ascending: false })
          .limit(5)
      ]);

      setData({ user, subscription, usage, setupProfile, recentSessions: recentSessions ?? [] });
      setLoading(false);
    }
    fetchData();
  }, [supabase]);

  if (loading) return null; // Let global loading handle it if needed

  const { user, subscription, usage, setupProfile, recentSessions } = data;
  const recentSessionList: RecentSession[] = Array.isArray(recentSessions) ? recentSessions : [];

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
             Welcome back, <span className="font-bold text-ember-400">{user?.user_metadata.full_name?.split(' ')[0] || "User"}</span>
          </h2>
          <p className="mt-2 text-slate-400">Here's your intelligence snapshot for Meeting Flow.</p>
        </div>
        <Link 
          href="/app/profile" 
          className="group flex items-center gap-2 text-[10px] font-black text-ember-400 hover:text-ember-300 transition-colors uppercase tracking-[0.2em]"
        >
          Account Profile <ChevronRight className="h-3 w-3 group-hover:translate-x-1 transition-transform" />
        </Link>
      </motion.div>

      <div className="grid gap-8 lg:grid-cols-[1fr_350px]">
        <div className="space-y-8">
          {/* Main Account Card */}
          <motion.div variants={item} className="group relative rounded-3xl border border-white/10 bg-white/[0.02] p-8 overflow-hidden">
            <div className="absolute top-0 right-0 h-32 w-32 bg-ember-500/5 blur-3xl rounded-full -translate-y-1/2 translate-x-1/2" />
            
            <div className="flex items-start justify-between">
               <div className="flex items-center gap-5">
                  <div className="h-16 w-16 rounded-[1.25rem] bg-gradient-to-br from-ember-300 to-ember-500 flex items-center justify-center shadow-lg text-slate-950">
                    <User className="h-8 w-8" />
                  </div>
                  <div>
                    <h2 className="text-2xl font-display font-bold text-white tracking-tight">{user?.user_metadata.full_name || user?.email}</h2>
                    <p className="text-slate-400 text-sm mt-0.5">{user?.email}</p>
                  </div>
               </div>
               <div className="px-3 py-1 rounded-full bg-white/5 border border-white/10 text-[10px] uppercase font-black tracking-widest text-slate-400">
                  Verified
               </div>
            </div>

            <div className="mt-8 grid gap-4 md:grid-cols-2">
               <div className="rounded-[1.5rem] border border-white/5 bg-white/[0.02] p-6 flex flex-col justify-between hover:bg-white/[0.04] transition-colors group">
                  <div>
                    <p className="text-[10px] uppercase font-black tracking-[0.2em] text-slate-500 mb-3 flex items-center gap-2">
                       <ShieldCheck className="h-3 w-3 text-emerald-400" />
                       Subscription
                    </p>
                    <p className="text-2xl font-display font-medium text-white tracking-tight capitalize">
                       {subscription?.plan_id === "unlimited" ? "Premium" : (subscription?.plan_id || "Free Tier")}
                    </p>
                  </div>
                  <Link href="/app/billing" className="mt-8 flex w-max items-center gap-2 text-xs font-bold text-ember-400 group-hover:text-ember-300 transition-colors uppercase tracking-widest">
                     Manage Billing <ArrowUpRight className="h-3 w-3 group-hover:translate-x-0.5 group-hover:-translate-y-0.5 transition-transform" />
                  </Link>
               </div>
               <div className="rounded-[1.5rem] border border-white/5 bg-white/[0.02] p-6 flex flex-col justify-between hover:bg-white/[0.04] transition-colors group">
                  <div>
                    <p className="text-[10px] uppercase font-black tracking-[0.2em] text-slate-500 mb-3 flex items-center gap-2">
                       <Settings className="h-3 w-3 text-cyan-400" />
                       Meeting Context
                    </p>
                    <p className="text-2xl font-display font-medium text-white tracking-tight capitalize">
                       {setupProfile?.role || "Not Configured"}
                    </p>
                    <p className="text-xs text-slate-400 mt-1">{setupProfile?.company_name || "No company targeted"}</p>
                  </div>
                  <Link href="/app/profile" className="mt-8 flex w-max items-center gap-2 text-xs font-bold text-cyan-500 group-hover:text-cyan-400 transition-colors uppercase tracking-widest">
                     Edit Profile <ArrowUpRight className="h-3 w-3 group-hover:translate-x-0.5 group-hover:-translate-y-0.5 transition-transform" />
                  </Link>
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

        {/* Usage Aside */}
        <aside className="space-y-8">
          <motion.div variants={item} className="rounded-3xl border border-white/10 bg-white/[0.02] p-8">
            <h4 className="text-[10px] font-black uppercase tracking-[0.2em] text-slate-500 mb-6">Usage Statistics</h4>
            <div className="space-y-3">
              <UsageBit icon={<Clock className="h-4 w-4" />} label="Runtime Minutes" value={`${usage?.total_minutes?.toFixed(1) || 0}m`} />
              <UsageBit icon={<Cpu className="h-4 w-4" />} label="AI Requests" value={usage?.total_requests || 0} />
              <UsageBit icon={<Zap className="h-4 w-4 inline text-ember-400" />} label="Intelligence Credits" value={usage?.total_credits || 0} />
            </div>
            <div className="mt-8 pt-6 border-t border-white/10">
               <p className="text-xs text-slate-500 font-medium">Credits refresh every billing cycle. <Link href="/app/billing" className="text-ember-400 hover:text-ember-300 hover:underline">View details</Link></p>
            </div>
          </motion.div>

          <motion.div variants={item} className="rounded-3xl border border-white/5 bg-white/[0.01] p-6 hover:bg-white/[0.03] transition-colors">
             <div className="flex items-center gap-3 text-white font-semibold text-sm mb-4">
                <LayoutDashboard className="h-4 w-4 text-slate-500" />
                Latest Setup
             </div>
             <p className="text-xs text-slate-400 leading-relaxed mb-6">
               {setupProfile?.role ? `Targeted as ${setupProfile.role} at ${setupProfile.company_name || 'Generic'}.` : "No profile configured yet."}
             </p>
             <Link href="/app/profile" className="flex items-center gap-1.5 text-[10px] font-black text-ember-400 hover:text-ember-300 group uppercase tracking-[0.2em] transition-colors w-max">
               Edit Profile <ChevronRight className="h-3 w-3 group-hover:translate-x-1 transition-transform" />
             </Link>
          </motion.div>

          <motion.div variants={item} className="rounded-3xl border border-white/5 bg-white/[0.01] p-6 hover:bg-white/[0.03] transition-colors">
            <div className="flex items-center gap-3 text-white font-semibold text-sm mb-4">
              <Clock className="h-4 w-4 text-slate-500" />
              Recent Sessions
            </div>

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
        </aside>
      </div>
    </motion.div>
  );
}

function UsageBit({ icon, label, value }: { icon: any, label: string, value: any }) {
  return (
    <div className="rounded-2xl border border-white/5 bg-white/[0.03] p-4 flex items-center justify-between">
       <div className="flex items-center gap-3">
          <div className="text-slate-400">{icon}</div>
          <span className="text-xs font-semibold text-slate-300">{label}</span>
       </div>
       <p className="text-lg font-display text-white font-medium">{value}</p>
    </div>
  );
}
