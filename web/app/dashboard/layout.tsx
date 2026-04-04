import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";
import { Footer } from "@/components/landing-primary/Footer";

export default async function AppLayout({
  children
}: {
  children: React.ReactNode;
}) {
  const supabase = await createClient();
  const {
    data: { user }
  } = await supabase.auth.getUser();

  if (!user) {
    redirect("/sign-in?next=/dashboard");
  }

  return (
    <>
      <main className="mx-auto max-w-7xl px-6 py-10 md:px-10 lg:px-12">
        {children}
      </main>
      <Footer />
    </>
  );
}
