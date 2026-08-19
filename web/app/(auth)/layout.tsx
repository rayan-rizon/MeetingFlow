import Link from "next/link";
import { ArrowLeft } from "lucide-react";
import { BrandLogo } from "@/components/brand-logo";

/**
 * Auth screens run without the marketing header/footer: nothing on the page
 * should compete with the single task of getting into the account.
 */
export default function AuthLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  return (
    <div className="relative isolate flex min-h-screen flex-col overflow-hidden bg-surface-base">
      {/* Ambient wash — one warm source, top-centre, matching the app overlay. */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="absolute -top-40 left-1/2 h-[520px] w-[900px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(246_165_13/0.16),transparent_68%)]" />
        <div className="absolute inset-0 bg-lattice-brand opacity-40" />
        <div className="absolute inset-x-0 bottom-0 h-64 bg-gradient-to-t from-surface-base to-transparent" />
      </div>

      <header className="flex items-center justify-between px-6 py-5 md:px-10">
        <BrandLogo
          href="/"
          className="group flex items-center gap-2.5"
          iconClassName="size-8 transition-transform duration-300 group-hover:scale-105"
          textClassName="font-display text-[17px] font-bold tracking-tight text-ink"
        />
        <Link
          href="/"
          className="inline-flex items-center gap-2 rounded-full border border-hairline bg-white/[0.03] px-4 py-2 text-[13px] font-medium text-ink-secondary transition-colors hover:bg-white/[0.07] hover:text-ink cursor-pointer"
        >
          <ArrowLeft className="size-3.5" />
          Back to site
        </Link>
      </header>

      <main id="main" className="flex flex-1 flex-col">
        {children}
      </main>

      <footer className="px-6 py-6 text-center text-xs text-ink-faint md:px-10">
        <span>© {new Date().getFullYear()} Meeting Flow</span>
        <span className="mx-2 text-ink-faint/50">·</span>
        <Link href="/privacy" className="transition-colors hover:text-ink-secondary cursor-pointer">
          Privacy
        </Link>
        <span className="mx-2 text-ink-faint/50">·</span>
        <Link href="/terms" className="transition-colors hover:text-ink-secondary cursor-pointer">
          Terms
        </Link>
      </footer>
    </div>
  );
}
