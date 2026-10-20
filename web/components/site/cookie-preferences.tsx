"use client";

import { useEffect, useRef, useState } from "react";
import { usePathname } from "next/navigation";
import { captureSignupChannel } from "@/lib/signup-acquisition-client";
import { DOWNLOAD_CONSENT_COOKIE } from "@/lib/software-downloads";
import { CONSENT_KEY, DEFAULT_CONSENT, GTM_ID, installerDetails, isMarketingPath, isTrackingUrlAllowed, initialConsent, parseConsent, publicPageDetails, type TrackingConsent } from "@/lib/marketing-tracking";

type TrackingWindow = Window & { dataLayer?: unknown[]; gtag?: (...args: unknown[]) => void };
const denied: TrackingConsent = { analytics: false, marketing: false };
function trackingWindow() { return window as TrackingWindow; }
function push(value: unknown) { (trackingWindow().dataLayer ??= []).push(value); }
// Google command queues require the standard arguments object, not an event array.
function googleCommand() { push(arguments); } // eslint-disable-line prefer-rest-params
function updateConsent(choice: TrackingConsent) {
  document.cookie = `${DOWNLOAD_CONSENT_COOKIE}=${choice.analytics ? "1" : "0"}; Path=/; Max-Age=31536000; SameSite=Lax; Secure`;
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
    document.cookie = `${DOWNLOAD_CONSENT_COOKIE}=${initialConsent(raw).analytics ? "1" : "0"}; Path=/; Max-Age=31536000; SameSite=Lax; Secure`;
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
      if (destination.origin === location.origin && /^\/api\/download\/(mac|windows)$/.test(destination.pathname)) return;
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
  return <>
    <button type="button" onClick={() => { setDraft(choice ?? DEFAULT_CONSENT); setCustomizing(false); setOpen(true); }} className="mx-auto mb-5 px-4 py-2 text-xs text-ink-secondary underline underline-offset-4 transition-colors hover:text-ink">Cookie preferences</button>
    {open && <section role="dialog" aria-modal="false" aria-label="Cookie preferences" aria-describedby="cookie-description" className="fixed bottom-3 right-3 z-[110] w-[calc(100%-1.5rem)] max-w-[348px] rounded-2xl border border-hairline-strong bg-surface-raised/95 p-3.5 text-xs text-ink shadow-panel backdrop-blur-xl sm:bottom-5 sm:right-5">
      <div className="flex items-center justify-between gap-3">
        <div className="flex items-center gap-2">
          <span aria-hidden="true" className="relative flex size-2 shrink-0">
            <span className="absolute inline-flex h-full w-full animate-ping rounded-full bg-brand-400 opacity-75" />
            <span className="relative inline-flex size-2 rounded-full bg-brand-400" />
          </span>
          <h2 className="font-display text-[13px] font-bold tracking-tight text-ink">A little privacy control</h2>
        </div>
        <button type="button" aria-label="Close cookie preferences" onClick={() => save(choice ?? DEFAULT_CONSENT)} className="flex size-6 items-center justify-center rounded-full text-ink-tertiary transition-all duration-150 hover:bg-white/[0.08] hover:text-ink active:scale-95 focus-visible:outline-2 focus-visible:outline-brand-400">
          <svg aria-hidden="true" width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round">
            <path d="m6 6 12 12M18 6 6 18" />
          </svg>
        </button>
      </div>

      <p id="cookie-description" className="mt-1 text-[11.5px] leading-relaxed text-ink-secondary">
        Analytics and ads start on. You can adjust choices or read our{" "}
        <a href="/privacy#cookies" className="text-ink-tertiary underline decoration-white/20 underline-offset-2 transition-colors hover:text-ink hover:decoration-brand-400 focus-visible:outline-2 focus-visible:outline-brand-400">
          privacy policy
        </a>
        .
      </p>

      {customizing && <div className="mt-2.5 divide-y divide-white/[0.06] rounded-xl border border-white/[0.08] bg-surface-sunken/80 px-3">
        <div className="flex min-h-9 items-center justify-between text-[11.5px]">
          <span className="text-ink">Essential <span className="ml-1 text-[10px] text-ink-tertiary">Site basics</span></span>
          <span className="font-mono text-[9.5px] uppercase tracking-wider text-ink-tertiary">Always on</span>
        </div>
        {([['analytics', 'Analytics', 'Visits & metrics'], ['marketing', 'Marketing', 'Campaign ads']] as const).map(([key, label, note]) => <label key={key} className="flex min-h-9 cursor-pointer items-center justify-between gap-2 text-[11.5px]">
          <span className="text-ink">{label}<span className="ml-1 text-[10px] text-ink-tertiary">{note}</span></span>
          <input type="checkbox" role="switch" aria-label={label} checked={draft[key]} onChange={e => setDraft({ ...draft, [key]: e.target.checked })} className="peer sr-only" />
          <span aria-hidden="true" className="relative h-4.5 w-8 shrink-0 rounded-full bg-white/15 transition-colors after:absolute after:left-0.5 after:top-0.5 after:size-3.5 after:rounded-full after:bg-white after:shadow-sm after:transition-transform peer-checked:bg-brand-400 peer-checked:shadow-[0_0_8px_rgba(255,85,0,0.4)] peer-checked:after:translate-x-3.5 peer-focus-visible:ring-2 peer-focus-visible:ring-brand-400 peer-focus-visible:ring-offset-2 peer-focus-visible:ring-offset-surface-raised" />
        </label>)}
      </div>}

      {customizing ? (
        <div className="mt-2.5 flex items-center justify-end gap-1.5">
          <button type="button" onClick={() => setCustomizing(false)} className="relative inline-flex h-7 items-center justify-center whitespace-nowrap rounded-full border border-white/10 bg-gradient-to-b from-white/[0.08] to-white/[0.02] px-3 text-[11px] font-semibold text-ink shadow-btn-3d-dark transition-all duration-150 hover:border-white/15 hover:from-white/[0.12] hover:to-white/[0.04] active:scale-[0.96] active:shadow-btn-3d-dark-active focus-visible:outline-2 focus-visible:outline-brand-400">
            Back
          </button>
          <button type="button" onClick={() => save(draft)} className="relative inline-flex h-7 items-center justify-center whitespace-nowrap rounded-full bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] px-3.5 text-[11px] font-semibold text-brand-fg shadow-btn-3d transition-all duration-150 hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover active:scale-[0.96] active:shadow-btn-3d-active focus-visible:outline-2 focus-visible:outline-brand-400">
            Save choices
          </button>
        </div>
      ) : (
        <div className="mt-3 flex items-center justify-between gap-1.5">
          <button type="button" onClick={() => setCustomizing(true)} className="rounded-full px-2.5 py-1 text-[11px] font-medium text-ink-tertiary transition-colors hover:bg-white/[0.05] hover:text-ink active:scale-[0.96] focus-visible:outline-2 focus-visible:outline-brand-400">
            Customize
          </button>
          <div className="flex items-center gap-1.5">
            <button type="button" onClick={() => save(denied)} className="relative inline-flex h-7 items-center justify-center whitespace-nowrap rounded-full border border-white/10 bg-gradient-to-b from-white/[0.08] to-white/[0.02] px-3 text-[11px] font-semibold text-ink shadow-btn-3d-dark transition-all duration-150 hover:border-white/15 hover:from-white/[0.12] hover:to-white/[0.04] hover:shadow-btn-3d-dark-hover active:scale-[0.96] active:shadow-btn-3d-dark-active focus-visible:outline-2 focus-visible:outline-brand-400">
              Reject all
            </button>
            <button type="button" onClick={() => save(DEFAULT_CONSENT)} className="relative inline-flex h-7 items-center justify-center whitespace-nowrap rounded-full bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] px-3.5 text-[11px] font-semibold text-brand-fg shadow-btn-3d transition-all duration-150 hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover active:scale-[0.96] active:shadow-btn-3d-active focus-visible:outline-2 focus-visible:outline-brand-400">
              Accept all
            </button>
          </div>
        </div>
      )}
    </section>}
  </>;
}
