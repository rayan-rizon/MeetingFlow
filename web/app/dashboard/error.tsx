'use client';

import { motion } from 'framer-motion';
import { AlertTriangle, ChevronRight } from 'lucide-react';
import Link from 'next/link';

export default function Error({
  error,
  reset,
}: {
  error: Error & { digest?: string };
  reset: () => void;
}) {
  return (
    <div className="space-y-8">
      <div className="rounded-[1.5rem] border border-white/10 bg-white/[0.02] p-8 space-y-6">
        <motion.div
          initial={{ opacity: 0, scale: 0.9 }}
          animate={{ opacity: 1, scale: 1 }}
          className="flex items-start gap-4"
        >
          <AlertTriangle className="h-6 w-6 text-red-400 mt-1 shrink-0" />
          <div className="flex-1 min-w-0">
            <h1 className="font-display text-2xl font-bold text-white mb-2">
              Something went wrong
            </h1>
            <p className="text-sm text-slate-400 mb-4">
              {error.message || 'An unexpected error occurred. Our team has been notified.'}
            </p>
            <div className="space-y-3 flex flex-col">
              <button
                onClick={reset}
                className="inline-flex items-center gap-2 rounded-lg bg-ember-500 hover:bg-ember-400 px-5 py-3 font-semibold text-slate-950 transition-colors"
              >
                Try again
                <ChevronRight className="h-4 w-4" />
              </button>
              <Link
                href="/dashboard"
                className="inline-flex items-center gap-2 text-emerald-400 hover:text-emerald-300 font-semibold transition-colors"
              >
                Return to dashboard
                <ChevronRight className="h-4 w-4" />
              </Link>
            </div>
          </div>
        </motion.div>
      </div>
    </div>
  );
}
