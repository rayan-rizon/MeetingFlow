import Link from "next/link";
import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";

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
    redirect("/sign-in?next=/app");
  }

  return (
    <main className="mx-auto max-w-7xl px-6 py-12 md:px-10 lg:px-12">
      <div className="mb-10 flex flex-col gap-4 md:flex-row md:items-end md:justify-between">
        <div>
          <p className="text-xs font-semibold uppercase tracking-[0.3em] text-ember-300">
            Account Workspace
          </p>
          <h1 className="mt-3 font-display text-4xl tracking-tight text-shell md:text-5xl">
            Auth, setup, billing, and download access
          </h1>
        </div>
        <div className="flex flex-wrap gap-3 text-sm">
          <Link href="/app" className="rounded-full border border-white/10 bg-white/[0.04] px-4 py-2 text-slate-200">
            Overview
          </Link>
          <Link href="/app/setup" className="rounded-full border border-white/10 bg-white/[0.04] px-4 py-2 text-slate-200">
            Setup
          </Link>
          <Link href="/app/billing" className="rounded-full border border-white/10 bg-white/[0.04] px-4 py-2 text-slate-200">
            Billing
          </Link>
        </div>
      </div>
      {children}
    </main>
  );
}
