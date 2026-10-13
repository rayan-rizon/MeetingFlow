import { SiteHeader } from "@/components/site/site-header";
import { SiteFooter } from "@/components/site/site-footer";
import { createClient } from "@/lib/supabase/server";
import { getDownloadCta } from "@/lib/platform";
import { CookiePreferences } from "@/components/site/cookie-preferences";

/**
 * Public marketing chrome. The app shell (`/dashboard`) and admin panel
 * (`/admin`) deliberately do not inherit this — they have their own navigation.
 */
export default async function SiteLayout({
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
    <div className="flex min-h-screen flex-col">
      <SiteHeader isAuthenticated={Boolean(user)} cta={cta} />
      <main id="main" className="flex-1">
        {children}
      </main>
      <SiteFooter />
      <CookiePreferences />
    </div>
  );
}
