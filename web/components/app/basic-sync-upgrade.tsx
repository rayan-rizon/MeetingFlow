import { ArrowRight, Check, Cloud, Laptop, Monitor, Globe } from "lucide-react";
import { LinkButton } from "@/components/ui/button";
import { Deck, DeckHeader } from "@/components/console/kit";
import styles from "@/app/dashboard/profiles/sync.module.css";

export function BasicSyncUpgrade() {
  return <Deck className="overflow-hidden">
    <DeckHeader title="Device sync" label="Included with every paid plan" />
    <div className="grid gap-8 p-5 sm:p-7 lg:grid-cols-[1fr_240px] lg:items-center">
      <div className="max-w-xl">
        <div className="mb-4 inline-flex size-11 items-center justify-center rounded-2xl border border-brand-400/20 bg-brand-400/10 text-brand-300"><Cloud className="size-5" aria-hidden="true" /></div>
        <h2 className="text-xl font-bold tracking-tight text-ink">Your setup, on every device</h2>
        <p className="mt-2 text-sm leading-relaxed text-ink-secondary">Keep your profiles, CV text, meeting context and preferences ready when you switch between Mac, Windows and the web.</p>
        <ul className="mt-5 space-y-2.5 text-sm text-ink-secondary">{["Prepare a profile once and use it everywhere", "Edit your context from your browser", "Keep working locally when you’re offline"].map(text => <li key={text} className="flex gap-2.5"><Check className="mt-0.5 size-4 shrink-0 text-brand-300" aria-hidden="true" />{text}</li>)}</ul>
        <div className="mt-6 flex flex-wrap items-center gap-3">
          <LinkButton href="/dashboard/billing?plan=starter#plans" size="sm" className={styles.action}>Upgrade to sync <ArrowRight className="size-3.5" aria-hidden="true" /></LinkButton>
          <LinkButton href="/pricing" variant="ghost" size="sm" className={styles.action}>Compare plans</LinkButton>
        </div>
        <p className="mt-3 text-xs leading-relaxed text-ink-faint">Available on Starter, Pro and Premium. Your current profiles stay saved on this device.</p>
      </div>
      <div className="space-y-3 rounded-2xl border border-hairline bg-white/[0.025] p-5" aria-label="Works across your devices">
        {[{ icon: Laptop, name: "Mac" }, { icon: Monitor, name: "Windows" }, { icon: Globe, name: "Web" }].map(({ icon: Icon, name }) => <div key={name} className="flex items-center gap-3 rounded-xl bg-white/[0.03] px-3 py-3 text-sm text-ink-secondary"><Icon className="size-4" aria-hidden="true"/><span>{name}</span><Cloud className="ml-auto size-3.5 text-brand-300" aria-hidden="true"/></div>)}
        <p className="text-xs leading-relaxed text-ink-faint">Meeting history, recordings and device permissions stay local.</p>
      </div>
    </div>
  </Deck>;
}
