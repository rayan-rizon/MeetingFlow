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
        { data: setupProfile }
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
          .maybeSingle()
      ]);

      setData({ user, subscription, usage, setupProfile });
      setLoading(false);
    }
    fetchData();
  }, [supabase]);

  if (loading) return null; // Let global loading handle it if needed

  const { user, subscription, usage, setupProfile } = data;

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
      className="max-w-7xl mx-auto px-6 py-10 md:px-10 lg:px-12 space-y-10"
    >
      {/* Welcome Header */}
      <motion.div variants={item} className="flex flex-col md:flex-row md:items-end justify-between gap-6">
        <div>
          <h1 className="text-4xl font-display font-bold text-white tracking-tight">
             Welcome back, <span className="text-ember-300">{user?.user_metadata.full_name?.split(' ')[0] || "User"}</span>
          </h1>
          <p className="mt-2 text-slate-400 font-medium">Here's your intelligence snapshot for Meeting Flow.</p>
        </div>
        <Link 
          href="/app/setup" 
          className="flex items-center gap-2 text-sm font-bold text-ember-300 hover:text-ember-200 transition-colors uppercase tracking-widest"
        >
          Quick Setup Profile <ChevronRight className="h-4 w-4" />
        </Link>
      </motion.div>

      <div className="grid gap-8 lg:grid-cols-[1fr_350px]">
        <div className="space-y-8">
          {/* Main Account Card */}
          <motion.div variants={item} className="group relative rounded-[2.5rem] border border-white/10 bg-white/[0.03] p-8 shadow-panel overflow-hidden">
            <div className="absolute top-0 right-0 h-32 w-32 bg-ember-500/5 blur-3xl rounded-full -translate-y-1/2 translate-x-1/2" />
            
            <div className="flex items-start justify-between">
               <div className="flex items-center gap-4">
                  <div className="h-16 w-16 rounded-2xl bg-gradient-to-br from-ember-400 to-ember-600 flex items-center justify-center shadow-lg text-slate-950">
                    <User className="h-8 w-8" />
                  </div>
                  <div>
                    <h2 className="text-2xl font-bold text-white">{user?.user_metadata.full_name || user?.email}</h2>
                    <p className="text-slate-400 text-sm mt-0.5">{user?.email}</p>
                  </div>
               </div>
               <div className="px-4 py-1.5 rounded-full bg-white/5 border border-white/10 text-[10px] uppercase font-black tracking-widest text-slate-400">
                  Account Verified
               </div>
            </div>

            <div className="mt-10 grid gap-6 md:grid-cols-2">
               <div className="rounded-3xl border border-white/5 bg-slate-950/40 p-6 flex flex-col justify-between group-hover:border-ember-400/20 transition-colors">
                  <div>
                    <p className="text-[10px] uppercase font-black tracking-[0.2em] text-slate-500 mb-4 flex items-center gap-2">
                       <ShieldCheck className="h-3 w-3 text-cyan-400" />
                       Active Subscription
                    </p>
                    <p className="text-2xl font-bold text-white uppercase tracking-tighter italic">
                       {subscription?.plan_id || "Free Tier"}
                    </p>
                  </div>
                  <Link href="/app/billing" className="mt-6 flex items-center gap-2 text-xs font-bold text-ember-300 hover:underline">
                     Manage Billing <ArrowUpRight className="h-3 w-3" />
                  </Link>
               </div>
               <div className="rounded-3xl border border-white/5 bg-slate-950/40 p-6 flex flex-col justify-between group-hover:border-cyan-400/20 transition-colors">
                  <div>
                    <p className="text-[10px] uppercase font-black tracking-[0.2em] text-slate-500 mb-4 flex items-center gap-2">
                       <Settings className="h-3 w-3 text-ember-400" />
                       Meeting Context
                    </p>
                    <p className="text-2xl font-bold text-white tracking-tight">
                       {setupProfile?.role || "Not Configured"}
                    </p>
                    <p className="text-xs text-slate-500 mt-1">{setupProfile?.company_name || "No company targeted"}</p>
                  </div>
                  <Link href="/app/setup" className="mt-6 flex items-center gap-2 text-xs font-bold text-cyan-300 hover:underline">
                     Update Profile <ArrowUpRight className="h-3 w-3" />
                  </Link>
               </div>
            </div>
          </motion.div>

          {/* Quick Tools */}
          <div className="grid gap-6 md:grid-cols-2">
             <motion.div variants={item} className="rounded-3xl border border-white/10 bg-white/[0.04] p-8 flex flex-col justify-between hover:bg-white/[0.06] transition-colors">
                <div>
                  <div className="h-12 w-12 rounded-2xl bg-white/5 border border-white/10 flex items-center justify-center mb-6 text-white">
                    <Download className="h-6 w-6" />
                  </div>
                  <h3 className="text-2xl font-bold text-white mb-2 tracking-tight">Native Clients</h3>
                  <p className="text-slate-400 text-sm leading-relaxed">Download the Meeting Flow runtime for your operating system.</p>
                </div>
                <div className="mt-8 flex flex-wrap gap-4">
                  <a href={appConfig.downloads.mac} className="flex h-12 items-center px-6 rounded-2xl bg-white text-slate-950 font-bold text-sm hover:scale-105 active:scale-95 transition-all">macOS</a>
                  <a href={appConfig.downloads.windows} className="flex h-12 items-center px-6 rounded-2xl border border-white/10 text-white font-bold text-sm hover:bg-white/5 active:scale-95 transition-all">Windows</a>
                </div>
             </motion.div>

             <motion.div variants={item} className="rounded-3xl border border-cyan-400/15 bg-cyan-400/5 p-8 flex flex-col justify-between hover:bg-cyan-400/10 transition-all group">
                <div>
                  <div className="h-12 w-12 rounded-2xl bg-cyan-400/10 border border-cyan-400/10 flex items-center justify-center mb-6 text-cyan-400">
                    <Zap className="h-6 w-6" />
                  </div>
                  <h3 className="text-2xl font-bold text-white mb-2 tracking-tight italic">Getting Started</h3>
                  <p className="text-slate-400 text-sm leading-relaxed">Learn how to configure your first meeting and generate live insights.</p>
                </div>
                <div className="mt-8">
                  <button className="flex h-12 w-full items-center justify-center rounded-2xl bg-cyan-400 text-slate-950 font-bold text-sm group-hover:shadow-[0_0_20px_rgba(34,211,238,0.2)] transition-all active:scale-95">Open Tutorial</button>
                </div>
             </motion.div>
          </div>
        </div>

        {/* Usage Aside */}
        <aside className="space-y-8">
          <motion.div variants={item} className="rounded-[2.5rem] border border-white/10 bg-white/[0.04] p-8 shadow-panel">
            <h4 className="text-xs font-black uppercase tracking-[0.3em] text-slate-500 mb-8">Usage Statistics</h4>
            <div className="space-y-4">
              <UsageBit icon={<Clock className="h-4 w-4" />} label="Runtime Minutes" value={`${usage?.total_minutes?.toFixed(1) || 0}m`} />
              <UsageBit icon={<Cpu className="h-4 w-4" />} label="AI Requests" value={usage?.total_requests || 0} />
              <UsageBit icon={<Zap className="h-4 w-4 inline text-ember-400" />} label="Intelligence Credits" value={usage?.total_credits || 0} />
            </div>
            <div className="mt-8 pt-6 border-t border-white/5">
               <p className="text-[10px] text-slate-600 font-medium">Credits refresh every billing cycle. See plan limits in <Link href="/pricing" className="text-ember-300">pricing</Link>.</p>
            </div>
          </motion.div>

          <motion.div variants={item} className="rounded-[2rem] border border-white/5 bg-slate-900/40 p-6">
             <div className="flex items-center gap-3 text-white font-bold text-sm mb-4">
                <LayoutDashboard className="h-4 w-4 text-slate-500" />
                Latest Setup
             </div>
             <p className="text-xs text-slate-400 leading-relaxed mb-4">
               {setupProfile?.role ? `Targeted as ${setupProfile.role} at ${setupProfile.company_name || 'Generic'}.` : "No profile configured yet."}
             </p>
             <Link href="/app/setup" className="text-xs font-black text-ember-300 uppercase tracking-widest hover:underline">Edit Context</Link>
          </motion.div>
        </aside>
      </div>
    </motion.div>
  );
}

function UsageBit({ icon, label, value }: { icon: any, label: string, value: any }) {
  return (
    <div className="rounded-2xl border border-white/5 bg-slate-950/30 p-5 hover:border-white/10 transition-colors">
       <div className="flex items-center gap-2 mb-2">
          <span className="text-slate-500">{icon}</span>
          <span className="text-[10px] uppercase font-black tracking-widest text-slate-500">{label}</span>
       </div>
       <p className="text-2xl font-bold text-white tracking-tighter">{value}</p>
    </div>
  );
}
