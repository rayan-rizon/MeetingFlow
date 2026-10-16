"use client";

import { useEffect, useRef, useState } from "react";
import { usePathname } from "next/navigation";
import { captureSignupChannel } from "@/lib/signup-acquisition-client";
import { CONSENT_KEY, DEFAULT_CONSENT, GTM_ID, installerDetails, isMarketingPath, isTrackingUrlAllowed, initialConsent, parseConsent, publicPageDetails, type TrackingConsent } from "@/lib/marketing-tracking";

type TrackingWindow = Window & { dataLayer?: unknown[]; gtag?: (...args: unknown[]) => void };
const denied: TrackingConsent = { analytics: false, marketing: false };
function trackingWindow() { return window as TrackingWindow; }
function push(value: unknown) { (trackingWindow().dataLayer ??= []).push(value); }
// Google command queues require the standard arguments object, not an event array.
function googleCommand() { push(arguments); } // eslint-disable-line prefer-rest-params
function updateConsent(choice: TrackingConsent) {
  const win = trackingWindow();
  win.gtag ??= googleCommand;
  win.gtag("consent", "update", {
    analytics_storage: choice.analytics ? "granted" : "denied",
    ad_storage: choice.marketing ? "granted" : "denied",
    ad_user_data: choice.marketing ? "granted" : "denied",
    ad_personalization: choice.marketing ? "granted" : "denied",
  });
}
function emit(name: "page_view" | "app_download", payload: Record<string, string>, choice: TrackingConsent) {
  if (!isTrackingUrlAllowed(window.location.href)) return;
  if (choice.analytics) push({ event: `mf_analytics_${name}`, mf_payload: payload });
  if (choice.marketing) push({ event: `mf_marketing_${name}`, mf_payload: payload });
}

export function CookiePreferences() {
  const pathname = usePathname();
  const [choice, setChoice] = useState<TrackingConsent | null>(null);
  const [open, setOpen] = useState(false);
  const [draft, setDraft] = useState(DEFAULT_CONSENT);
  const [customizing, setCustomizing] = useState(false);
  const [enabled, setEnabled] = useState(false);
  const lastViews = useRef({ analytics: "", marketing: "" });

  useEffect(() => {
    // Keep the initial client render identical to SSR. Host checks happen after mount.
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setEnabled(process.env.NODE_ENV === "production" && /^(www\.)?meetingflowapp\.com$/.test(location.hostname));
  }, []);

  useEffect(() => {
    if (!enabled) return;
    let raw: string | null = null;
    try { raw = localStorage.getItem(CONSENT_KEY); } catch { /* Storage may be disabled. */ }
    // Hydrate browser-only preferences after SSR; the initial render grants nothing.
    captureSignupChannel(initialConsent(raw).analytics);
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setChoice(initialConsent(raw)); setDraft(initialConsent(raw)); setOpen(parseConsent(raw) === null);
    const win = trackingWindow();
    win.gtag ??= googleCommand;
    win.gtag("consent", "default", { analytics_storage: "denied", ad_storage: "denied", ad_user_data: "denied", ad_personalization: "denied" });
  }, [enabled]);

  useEffect(() => {
    if (!enabled) return;
    // Vendor SDKs observe SPA history themselves. A full navigation unloads them
    // before an account URL can enter their automatic history listeners.
    function leavePublicSite(event: MouseEvent) {
      if (event.defaultPrevented || event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
      const anchor = event.target instanceof Element ? event.target.closest("a[href]") : null;
      if (!(anchor instanceof HTMLAnchorElement) || anchor.download || (anchor.target && anchor.target !== "_self")) return;
      const destination = new URL(anchor.href);
      if (destination.origin === location.origin && !isTrackingUrlAllowed(destination.href)) {
        event.preventDefault();
        window.location.assign(destination.href);
      }
    }
    document.addEventListener("click", leavePublicSite, true);
    return () => document.removeEventListener("click", leavePublicSite, true);
  }, [enabled]);

  useEffect(() => {
    if (!enabled || !choice || !isMarketingPath(pathname) || !isTrackingUrlAllowed(window.location.href)) return;
    updateConsent(choice);
    if (!choice.analytics && !choice.marketing) return;
    if (!document.getElementById("mf-gtm")) {
      push({ "gtm.start": Date.now(), event: "gtm.js" });
      const script = document.createElement("script");
      script.id = "mf-gtm"; script.async = true;
      script.src = `https://www.googletagmanager.com/gtm.js?id=${GTM_ID}`;
      document.head.appendChild(script);
    }
    const page = publicPageDetails(window.location.href, document.referrer);
    const viewChoice = {
      analytics: choice.analytics && lastViews.current.analytics !== pathname,
      marketing: choice.marketing && lastViews.current.marketing !== pathname,
    };
    emit("page_view", page, viewChoice);
    if (choice.analytics) lastViews.current.analytics = pathname;
    if (choice.marketing) lastViews.current.marketing = pathname;
    function onClick(event: MouseEvent) {
      if (event.defaultPrevented || event.button !== 0) return;
      const anchor = event.target instanceof Element ? event.target.closest("a[href]") : null;
      if (!(anchor instanceof HTMLAnchorElement)) return;
      const details = installerDetails(anchor.href);
      if (details) emit("app_download", { ...publicPageDetails(window.location.href, document.referrer), ...details }, choice!);
    }
    document.addEventListener("click", onClick);
    return () => document.removeEventListener("click", onClick);
  }, [choice, pathname, enabled]);

  function save(next: TrackingConsent) {
    captureSignupChannel(next.analytics);
    try { localStorage.setItem(CONSENT_KEY, JSON.stringify(next)); } catch { /* Session choice still works. */ }
    const withdrawing = choice && ((choice.analytics && !next.analytics) || (choice.marketing && !next.marketing));
    updateConsent(next); setChoice(next); setDraft(next); setOpen(false);
    // Unload already running vendor scripts after withdrawing permission.
    if (withdrawing) window.location.reload();
  }
  if (!enabled) return null;
  const actionClass = "min-h-10 rounded-lg px-3 py-2 text-xs font-medium transition-colors focus-visible:outline-2 focus-visible:outline-orange-300";
  return <>
    <button type="button" onClick={() => { setDraft(choice ?? DEFAULT_CONSENT); setCustomizing(false); setOpen(true); }} className="mx-auto mb-5 px-4 py-2 text-xs text-ink-secondary underline underline-offset-4 hover:text-white">Cookie preferences</button>
    {open && <section role="dialog" aria-modal="false" aria-label="Cookie preferences" aria-describedby="cookie-description" className="fixed bottom-3 right-3 z-[110] w-[calc(100%-1.5rem)] max-w-[340px] rounded-xl border border-white/15 bg-[#141210]/95 p-3.5 text-xs leading-relaxed text-white shadow-[0_8px_32px_rgba(0,0,0,0.45)] backdrop-blur-xl sm:bottom-5 sm:right-5">
      <div className="flex items-center justify-between gap-3">
        <div className="flex items-center gap-2"><span aria-hidden="true" className="size-1.5 rounded-full bg-orange-500" /><h2 className="text-sm font-semibold tracking-tight">A little privacy control</h2></div>
        <button type="button" aria-label="Close cookie preferences" onClick={() => save(choice ?? DEFAULT_CONSENT)} className="-mr-1 -mt-1 flex size-8 items-center justify-center rounded-lg text-white/50 hover:bg-white/10 hover:text-white focus-visible:outline-2 focus-visible:outline-orange-300"><svg aria-hidden="true" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round"><path d="m6 6 12 12M18 6 6 18" /></svg></button>
      </div>
      <p id="cookie-description" className="mt-1 text-[11px] text-white/60">Analytics and ads start on. You can turn them off or customize your choices anytime.</p>
      {customizing && <div className="mt-3 divide-y divide-white/10 rounded-lg border border-white/10 px-3">
        <div className="flex min-h-10 items-center justify-between"><span className="text-white/80">Essential <span className="ml-1 text-[10px] text-white/40">Site basics</span></span><span className="text-[10px] text-white/45">Always on</span></div>
        {([['analytics', 'Analytics', 'Visits & downloads'], ['marketing', 'Marketing', 'Meta ads']] as const).map(([key, label, note]) => <label key={key} className="flex min-h-11 cursor-pointer items-center justify-between gap-2">
          <span className="text-white/80">{label}<span className="ml-1 text-[10px] text-white/40">{note}</span></span>
          <input type="checkbox" role="switch" aria-label={label} checked={draft[key]} onChange={e => setDraft({ ...draft, [key]: e.target.checked })} className="peer sr-only" />
          <span aria-hidden="true" className="relative h-5 w-8 shrink-0 rounded-full bg-white/15 transition-colors after:absolute after:left-0.5 after:top-0.5 after:size-4 after:rounded-full after:bg-white/90 after:transition-transform peer-checked:bg-orange-500 peer-checked:after:translate-x-3 peer-focus-visible:ring-2 peer-focus-visible:ring-orange-300 peer-focus-visible:ring-offset-2 peer-focus-visible:ring-offset-[#141210]" />
        </label>)}
      </div>}
      <div className="mt-3 grid grid-cols-2 gap-2">
        <button type="button" onClick={() => customizing ? setCustomizing(false) : setCustomizing(true)} className={actionClass + " border border-white/15 text-white/80 hover:bg-white/10"}>{customizing ? 'Back' : 'Customize'}</button>
        <button type="button" onClick={() => save(customizing ? draft : DEFAULT_CONSENT)} className={actionClass + " border border-orange-400/30 bg-orange-500/15 text-orange-200 hover:bg-orange-500/25"}>{customizing ? 'Save choices' : 'Accept all'}</button>
      </div>
      <div className="mt-1 flex items-center justify-between">
        <a href="/privacy#cookies" className="py-2 text-[10px] text-white/45 underline underline-offset-2 hover:text-white focus-visible:outline-2 focus-visible:outline-orange-300">Privacy policy</a>
        <button type="button" onClick={() => save(denied)} className="min-h-9 px-2 text-[11px] text-white/65 underline underline-offset-2 hover:text-white focus-visible:outline-2 focus-visible:outline-orange-300">Reject all</button>
      </div>
    </section>}
  </>;
}
