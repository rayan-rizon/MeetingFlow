import { SiteHeader } from "@/components/site/site-header";
import { SiteFooter } from "@/components/site/site-footer";
import { createClient } from "@/lib/supabase/server";
import { getPrimaryDownloadHref } from "@/lib/downloads";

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
  const {
    data: { user },
  } = await supabase.auth.getUser();

  return (
    <div className="flex min-h-screen flex-col">
      <SiteHeader
        isAuthenticated={Boolean(user)}
        downloadHref={getPrimaryDownloadHref()}
      />
      <main id="main" className="flex-1">
        {children}
      </main>
      <SiteFooter />
    </div>
  );
}
