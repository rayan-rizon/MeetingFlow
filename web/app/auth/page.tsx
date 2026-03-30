import { redirect } from "next/navigation";
import { AuthForm } from "@/components/auth/auth-form";
import { createClient } from "@/lib/supabase/server";

export default async function AuthPage({
  searchParams
}: {
  searchParams: Promise<{ next?: string }>;
}) {
  const params = await searchParams;
  const supabase = await createClient();
  const {
    data: { user }
  } = await supabase.auth.getUser();

  if (user) {
    redirect(params.next ?? "/app");
  }

  return (
    <main className="mx-auto grid min-h-[calc(100vh-80px)] max-w-7xl gap-14 px-6 py-16 md:px-10 lg:grid-cols-[0.95fr_1.05fr] lg:items-center lg:px-12">
      <section className="space-y-6">
        <p className="text-xs font-semibold uppercase tracking-[0.32em] text-amber-300">
          Account Access
        </p>
        <h1 className="font-display text-5xl leading-none tracking-tight text-shell md:text-7xl">
          Sign in online. Continue in the desktop app.
        </h1>
        <p className="max-w-xl text-lg leading-8 text-slate-300">
          Use the web account surface to create your identity, save meeting
          context, choose a plan, and manage billing with less friction.
        </p>
        <div className="grid gap-4 md:grid-cols-2">
          <div className="rounded-[1.5rem] border border-white/10 bg-white/[0.04] p-5">
            <p className="text-sm font-semibold text-white">Email and Google auth</p>
            <p className="mt-2 text-sm leading-6 text-slate-300">
              The flow matches the native product surface and uses the same
              Supabase project.
            </p>
          </div>
          <div className="rounded-[1.5rem] border border-white/10 bg-white/[0.04] p-5">
            <p className="text-sm font-semibold text-white">Protected workspace</p>
            <p className="mt-2 text-sm leading-6 text-slate-300">
              Once authenticated, you land in an account area with setup,
              billing, and download access.
            </p>
          </div>
        </div>
      </section>
      <AuthForm />
    </main>
  );
}
