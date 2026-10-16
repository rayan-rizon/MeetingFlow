import Link from "next/link";
import { Database } from "lucide-react";

export function AdminSetupNotice() {
  return <main className="mx-auto flex min-h-screen max-w-lg flex-col justify-center px-6 py-20">
    <Database aria-hidden="true" className="size-8 text-warn" />
    <h1 className="mt-6 font-display text-2xl font-bold text-ink">Admin tools are temporarily unavailable</h1>
    <p className="mt-3 text-sm leading-relaxed text-ink-secondary">The admin setup needs attention. Contact the person who manages this workspace and share the reference below.</p>
    <p className="mt-3 font-mono text-xs text-ink-tertiary">Reference: ADMIN_SETUP_REQUIRED</p>
    <div className="mt-6 flex flex-wrap gap-4 text-sm font-semibold">
      <Link href="/dashboard" className="underline underline-offset-4">Back to dashboard</Link>
      <Link href="/contact" className="underline underline-offset-4">Contact support</Link>
    </div>
  </main>;
}
