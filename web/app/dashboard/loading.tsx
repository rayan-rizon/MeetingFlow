export default function AppLoading() {
  return (
    <div className="flex h-[50vh] flex-col items-center justify-center space-y-4">
      <div className="relative h-12 w-12 h-12">
        <div className="absolute inset-0 animate-ping rounded-full bg-ember-400/20" />
        <div className="relative h-12 w-12 animate-pulse rounded-full border-2 border-ember-300/40 bg-ember-400/10 shadow-[0_0_20px_rgba(251,191,36,0.2)]" />
      </div>
      <p className="animate-pulse text-sm font-medium uppercase tracking-[0.25em] text-slate-400">
        Loading workspace...
      </p>
    </div>
  );
}
