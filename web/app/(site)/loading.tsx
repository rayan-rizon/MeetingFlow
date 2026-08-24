/**
 * Shown while a marketing route's server data resolves. Mirrors the shared
 * page header rhythm (eyebrow → title → body) so the swap to real content
 * doesn't shift the layout.
 */
export default function SiteLoading() {
  return (
    <div
      className="mx-auto min-h-screen max-w-content px-6 pt-32 pb-24 md:px-10"
      aria-busy="true"
    >
      <span className="sr-only">Loading…</span>

      <div className="mx-auto max-w-2xl space-y-4 text-center">
        <div className="skeleton mx-auto h-3 w-28 rounded" />
        <div className="skeleton mx-auto h-12 w-full max-w-lg rounded-xl" />
        <div className="skeleton mx-auto h-4 w-full max-w-md rounded" />
      </div>

      <div className="mt-16 grid gap-4 md:grid-cols-3">
        {[0, 1, 2].map((i) => (
          <div key={i} className="mf-card h-56" />
        ))}
      </div>
    </div>
  );
}
