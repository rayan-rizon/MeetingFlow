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
      <div className="mb-12 flex flex-col gap-6 md:flex-row md:items-center md:justify-between border-b border-white/10 pb-6">
        <div>
          <p className="text-[10px] font-black uppercase tracking-[0.3em] text-ember-400 mb-2">
            Account Workspace
          </p>
          <h1 className="font-display text-3xl font-bold tracking-tight text-white md:text-4xl">
            Dashboard
          </h1>
        </div>
        <nav className="flex flex-wrap gap-2 text-sm font-semibold">
          <Link href="/app" className="rounded-full border border-white/5 bg-white/5 hover:bg-white/10 transition-colors px-5 py-2 text-slate-300 hover:text-white">
            Overview
          </Link>
          <Link href="/app/setup" className="rounded-full border border-white/5 bg-transparent hover:bg-white/5 transition-colors px-5 py-2 text-slate-400 hover:text-white">
            Setup
          </Link>
          <Link href="/app/billing" className="rounded-full border border-white/5 bg-transparent hover:bg-white/5 transition-colors px-5 py-2 text-slate-400 hover:text-white">
            Billing
          </Link>
        </nav>
      </div>
      {children}
    </main>
  );
}
