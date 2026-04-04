'use client';

export default function GlobalError({
  error,
  reset,
}: {
  error: Error & { digest?: string };
  reset: () => void;
}) {
  return (
    <html>
      <body className="min-h-screen bg-graphite flex items-center justify-center text-white">
        <div className="max-w-md text-center space-y-6">
          <h1 className="font-display text-3xl font-bold">Something went wrong</h1>
          <p className="text-slate-400">{error.message || 'An unexpected error occurred'}</p>
          <button
            onClick={reset}
            className="inline-block rounded-lg bg-ember-500 hover:bg-ember-400 px-6 py-3 font-semibold text-slate-950 transition-colors"
          >
            Try again
          </button>
        </div>
      </body>
    </html>
  );
}
