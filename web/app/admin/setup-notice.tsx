import Link from "next/link";
import { Database, Terminal } from "lucide-react";

const MIGRATION = "20260810120000_admin_roles_and_analytics.sql";

/**
 * Shown when /admin is reachable but the database has not been migrated yet.
 * Better an explicit setup screen than a stack trace about a missing function.
 */
export function AdminSetupNotice() {
  return (
    <div className="mx-auto flex min-h-screen max-w-2xl flex-col justify-center px-6 py-20">
      <span className="flex size-11 items-center justify-center rounded-xl border border-warn/25 bg-warn-dim text-warn">
        <Database className="size-5" />
      </span>

      <h1 className="mt-6 font-display text-2xl font-bold text-ink">
        Admin panel is not provisioned yet
      </h1>
      <p className="mt-3 text-[14px] leading-relaxed text-ink-secondary">
        The role table and analytics functions this panel depends on have not
        been applied to the database this deployment points at. Run the
        migration, then grant yourself the admin role.
      </p>

      <div className="mt-8 space-y-4">
        <section className="rounded-2xl border border-hairline-subtle bg-surface-raised p-5">
          <p className="mf-eyebrow mb-3">1 · Apply the migration</p>
          <pre className="overflow-x-auto rounded-lg border border-hairline-subtle bg-surface-sunken p-3 font-mono text-[12px] leading-relaxed text-ink-secondary">
            <code>supabase db push</code>
          </pre>
          <p className="mt-2.5 text-[12px] text-ink-tertiary">
            Applies{" "}
            <code className="rounded bg-white/[0.06] px-1.5 py-0.5 font-mono text-[11px] text-ink">
              supabase/migrations/{MIGRATION}
            </code>
          </p>
        </section>

        <section className="rounded-2xl border border-hairline-subtle bg-surface-raised p-5">
          <p className="mf-eyebrow mb-3">2 · Grant yourself admin</p>
          <p className="mb-3 text-[12px] leading-relaxed text-ink-tertiary">
            Run this in the Supabase SQL editor. The table is deliberately not
            writable through the public API, so nobody can self-promote.
          </p>
          <pre className="overflow-x-auto rounded-lg border border-hairline-subtle bg-surface-sunken p-3 font-mono text-[12px] leading-relaxed text-ink-secondary">
            <code>{`insert into public.user_roles (user_id, role)
select id, 'admin' from auth.users
where email = 'you@example.com'
on conflict (user_id) do update set role = 'admin';`}</code>
          </pre>
        </section>

        <section className="rounded-2xl border border-hairline-subtle bg-surface-raised p-5">
          <p className="mf-eyebrow mb-3">3 · Reload</p>
          <p className="flex items-center gap-2 text-[12px] text-ink-tertiary">
            <Terminal className="size-3.5" />
            Sign out and back in so the session picks up the new role.
          </p>
        </section>
      </div>

      <Link
        href="/dashboard"
        className="mt-8 inline-flex h-10 w-fit items-center rounded-xl border border-hairline bg-white/[0.04] px-5 text-[13px] font-semibold text-ink transition-colors hover:bg-white/[0.08]"
      >
        Back to dashboard
      </Link>
    </div>
  );
}
