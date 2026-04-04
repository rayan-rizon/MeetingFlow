"use client";

import { motion } from "framer-motion";

export function DashboardSkeleton() {
  return (
    <motion.div
      initial={{ opacity: 0 }}
      animate={{ opacity: 1 }}
      exit={{ opacity: 0 }}
      className="space-y-6"
    >
      {/* Header skeleton */}
      <div className="flex items-center gap-4 mb-8">
        <div className="h-12 w-12 rounded-full bg-white/5 animate-pulse" />
        <div className="space-y-2">
          <div className="h-6 w-48 rounded bg-white/5 animate-pulse" />
          <div className="h-4 w-32 rounded bg-white/5 animate-pulse" />
        </div>
      </div>

      {/* Cards grid skeleton */}
      <div className="grid gap-4 md:grid-cols-3">
        {[1, 2, 3].map((i) => (
          <div
            key={i}
            className="rounded-3xl border border-white/5 bg-white/[0.02] p-6 h-40"
          >
            <div className="h-4 w-24 rounded bg-white/5 animate-pulse mb-4" />
            <div className="h-8 w-32 rounded bg-white/5 animate-pulse" />
          </div>
        ))}
      </div>

      {/* Main content skeleton */}
      <div className="grid gap-6 lg:grid-cols-[1fr_320px]">
        <div className="rounded-3xl border border-white/5 bg-white/[0.02] p-6 h-64">
          <div className="h-4 w-32 rounded bg-white/5 animate-pulse mb-6" />
          <div className="space-y-3">
            {[1, 2, 3, 4].map((i) => (
              <div key={i} className="h-12 rounded-lg bg-white/5 animate-pulse" />
            ))}
          </div>
        </div>
        <div className="rounded-3xl border border-white/5 bg-white/[0.02] p-6 h-48">
          <div className="h-4 w-28 rounded bg-white/5 animate-pulse mb-4" />
          <div className="h-24 rounded-lg bg-white/5 animate-pulse" />
        </div>
      </div>
    </motion.div>
  );
}
