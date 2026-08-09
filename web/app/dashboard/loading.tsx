/**
 * Structural skeleton: same grid as the overview, so the layout does not jump
 * when the real content resolves.
 */
export default function DashboardLoading() {
  return (
    <div className="space-y-10" aria-busy="true" aria-live="polite">
      <span className="sr-only">Loading your workspace…</span>

      <div className="space-y-3">
        <div className="skeleton h-3 w-40 rounded" />
        <div className="skeleton h-8 w-64 rounded-lg" />
        <div className="skeleton h-4 w-80 rounded" />
      </div>

      <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">
        {[0, 1, 2, 3].map((i) => (
          <div key={i} className="mf-card p-5">
            <div className="skeleton h-3 w-20 rounded" />
            <div className="skeleton mt-4 h-8 w-24 rounded-lg" />
            <div className="skeleton mt-3 h-3 w-28 rounded" />
          </div>
        ))}
      </div>

      <div className="grid gap-6 xl:grid-cols-[minmax(0,1fr)_340px]">
        <div className="space-y-6">
          <div className="mf-panel h-56 p-6">
            <div className="skeleton h-3 w-24 rounded" />
            <div className="skeleton mt-4 h-6 w-48 rounded" />
          </div>
          <div className="mf-panel h-72 p-6">
            <div className="skeleton h-3 w-24 rounded" />
            <div className="mt-6 space-y-3">
              {[0, 1, 2, 3].map((i) => (
                <div key={i} className="skeleton h-12 rounded-xl" />
              ))}
            </div>
          </div>
        </div>
        <div className="space-y-6">
          <div className="mf-card h-60" />
          <div className="mf-card h-44" />
        </div>
      </div>
    </div>
  );
}
