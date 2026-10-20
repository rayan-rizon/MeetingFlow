import { ArrowRight, Check, Cloud, Laptop, Monitor, Globe } from "lucide-react";
import { LinkButton } from "@/components/ui/button";
import { Deck, DeckHeader } from "@/components/console/kit";
import styles from "@/app/dashboard/profiles/sync.module.css";

const BENEFITS = ["Prepare a profile once and use it everywhere", "Edit your context from your browser", "Keep working locally when you’re offline"];
const DEVICES = [{ icon: Laptop, name: "Mac" }, { icon: Monitor, name: "Windows" }, { icon: Globe, name: "Web" }];

export function BasicSyncUpgrade() {
  return <Deck className={`${styles.deck} overflow-hidden`}>
    <DeckHeader title="Device sync" label="Included with every paid plan" />
    <div className="grid gap-8 p-5 sm:p-7 lg:grid-cols-[1fr_280px] lg:gap-10">
      <div className="min-w-0 max-w-xl">
        <div className="flex items-center gap-3.5">
          <span className="inline-flex size-11 shrink-0 items-center justify-center rounded-2xl border border-brand-400/20 bg-brand-400/10 text-brand-300"><Cloud className="size-5" aria-hidden="true" /></span>
          <h2 className="text-xl font-bold tracking-tight text-ink">Your setup, on every device</h2>
        </div>
        <p className="mt-4 max-w-[46ch] text-sm leading-relaxed text-ink-secondary">Keep your profiles, CV text, meeting context and preferences ready when you switch between Mac, Windows and the web.</p>
        <ul className="mt-5 space-y-3 text-sm text-ink">{BENEFITS.map(text => <li key={text} className="flex items-center gap-3"><span className="inline-flex size-5 shrink-0 items-center justify-center rounded-full bg-brand-400/12 text-brand-300"><Check className="size-3" strokeWidth={3} aria-hidden="true" /></span>{text}</li>)}</ul>
        <div className="mt-6 flex flex-wrap items-center gap-x-4 gap-y-3">
          <LinkButton href="/dashboard/billing?plan=starter#plans" size="sm" className={`${styles.action} ${styles.primary}`}>Upgrade to sync <ArrowRight className="size-3.5" aria-hidden="true" /></LinkButton>
          <LinkButton href="/pricing" variant="ghost" size="sm" className={styles.action}>Compare plans</LinkButton>
        </div>
        <p className="mt-4 text-xs leading-relaxed text-ink-tertiary">Available on Starter, Pro and Premium. Your current profiles stay saved on this device.</p>
      </div>
      <div className="flex flex-col justify-center rounded-2xl border border-hairline bg-white/[0.025] p-4" role="group" aria-label="Works across your devices">
        <ul className={`${styles.devices} space-y-2`}>{DEVICES.map(({ icon: Icon, name }, i) => <li key={name} className="flex items-center gap-3 rounded-xl border border-hairline-subtle bg-white/[0.03] py-2.5 pl-2.5 pr-3.5 text-sm font-medium text-ink">
          <span className="inline-flex size-8 shrink-0 items-center justify-center rounded-lg bg-white/[0.05] text-ink-secondary"><Icon className="size-4" aria-hidden="true" /></span>
          <span>{name}</span>
          <Cloud className={`${styles.cloud} ml-auto size-4`} style={{ transitionDelay: `${i * 45}ms` }} aria-hidden="true" />
        </li>)}</ul>
        <p className="mt-4 px-0.5 text-xs leading-relaxed text-ink-tertiary">Meeting history, recordings and device permissions stay local.</p>
      </div>
    </div>
  </Deck>;
}
