import { SiteHeader } from "@/components/site/site-header";
import { SiteFooter } from "@/components/site/site-footer";
import { createClient } from "@/lib/supabase/server";
import { getDownloadCta } from "@/lib/platform";

/**
 * Auth screens include the full site navigation navbar and footer,
 * ensuring users can easily navigate back to product sections or pricing.
 */
export default async function AuthLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  const supabase = await createClient();
  const [
    {
      data: { user },
    },
    cta,
  ] = await Promise.all([supabase.auth.getUser(), getDownloadCta()]);

  return (
    <div className="relative isolate flex min-h-screen flex-col bg-surface-base">
      {/* Ambient wash — one warm source, top-centre, matching the app overlay. */}
      <div
        aria-hidden="true"
        className="pointer-events-none absolute inset-0 -z-10"
      >
        <div className="absolute -top-40 left-1/2 h-[520px] w-[900px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(255_85_0/0.16),transparent_68%)]" />
        <div className="absolute inset-0 bg-lattice-brand opacity-40" />
        <div className="absolute inset-x-0 bottom-0 h-64 bg-gradient-to-t from-surface-base to-transparent" />
      </div>

      <SiteHeader isAuthenticated={Boolean(user)} cta={cta} />

      <main id="main" className="flex flex-1 flex-col pt-20 sm:pt-24 pb-12">
        {children}
      </main>

      <SiteFooter />
    </div>
  );
}
