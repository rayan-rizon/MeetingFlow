"use client";

import Script from "next/script";
import { useEffect, useRef, useState } from "react";

type TurnstileApi = {
  render(container: HTMLElement, options: Record<string, unknown>): string;
  remove(widgetId: string): void;
};

declare global {
  interface Window { turnstile?: TurnstileApi }
}

export function TurnstileCheck({ siteKey, action, onToken, onError }: {
  siteKey: string;
  action: string;
  onToken: (token: string | null) => void;
  onError: (message: string | null) => void;
}) {
  const container = useRef<HTMLDivElement>(null);
  const [ready, setReady] = useState(false);
  const [verified, setVerified] = useState(false);
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    if (!ready || !container.current || !window.turnstile || !siteKey) return;
    const api = window.turnstile;
    let active = true;
    let widget: string;
    const fail = () => {
      if (!active) return;
      setVerified(false);
      setFailed(true);
      onToken(null);
      onError("Security check could not load. Reload the page and try again.");
    };
    try {
      widget = api.render(container.current, {
        sitekey: siteKey,
        action,
        theme: "dark",
        size: "flexible",
        appearance: "interaction-only",
        "response-field": false,
        callback: (token: string) => {
          if (!active) return;
          setVerified(true);
          setFailed(false);
          onToken(token);
        },
        "expired-callback": () => {
          if (!active) return;
          setVerified(false);
          onToken(null);
        },
        "error-callback": () => { fail(); return true; },
        "timeout-callback": fail,
      });
    } catch { fail(); }
    return () => {
      active = false;
      if (widget) api.remove(widget);
    };
  }, [ready, siteKey, action, onToken, onError]);

  return (
    <div className="mt-4" aria-label="Security verification">
      <Script
        id="cloudflare-turnstile"
        src="https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit"
        strategy="afterInteractive"
        onReady={() => setReady(true)}
        onError={() => {
          setFailed(true);
          onToken(null);
          onError("Security check could not load. Reload the page and try again.");
        }}
      />
      <div ref={container} />
      <p className="mt-2 text-[12px] text-ink-tertiary" role="status" aria-live="polite">
        {failed ? "Security check unavailable." : verified ? "Security check complete." : "Checking your browser…"}
      </p>
      {failed ? <button type="button" onClick={() => window.location.reload()}
        className="mt-2 cursor-pointer text-[13px] font-semibold text-brand-300 underline underline-offset-2">
        Reload security check
      </button> : null}
    </div>
  );
}
