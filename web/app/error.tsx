'use client';

import Link from 'next/link';

export default function Error({
  error,
  reset,
}: {
  error: Error & { digest?: string };
  reset: () => void;
}) {
  return (
    <div className="min-h-screen bg-graphite flex items-center justify-center px-4">
      <div className="max-w-md text-center space-y-6">
        <div>
          <h1 className="font-display text-4xl font-bold text-white mb-2">
            Oops!
          </h1>
          <p className="text-slate-400 text-lg">
            {error.message || 'Something went wrong'}
          </p>
        </div>
        
        <div className="space-y-3">
          <button
            onClick={reset}
            className="w-full rounded-lg bg-ember-500 hover:bg-ember-400 px-6 py-3 font-semibold text-slate-950 transition-colors"
          >
            Try again
          </button>
          <Link
            href="/"
            className="block rounded-lg border border-white/20 hover:bg-white/5 px-6 py-3 font-semibold text-white transition-colors"
          >
            Go to home
          </Link>
        </div>

        {process.env.NODE_ENV === 'development' && (
          <div className="mt-8 text-left p-4 rounded-lg bg-red-500/10 border border-red-500/20">
            <p className="text-xs font-mono text-red-400 wrap-break-word">
              {error?.stack}
            </p>
          </div>
        )}
      </div>
    </div>
  );
}
