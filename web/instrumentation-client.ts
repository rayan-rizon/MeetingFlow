import * as Sentry from "@sentry/nextjs";

const dsn = process.env.NEXT_PUBLIC_SENTRY_DSN;

if (dsn) Sentry.init({
  dsn,

  // Events go through our own /monitoring relay (app/monitoring/route.ts), which
  // pins the project. Cookies are never attached to those requests: the relay is
  // same-origin, so the default `credentials: "same-origin"` would send the
  // visitor's Supabase session with every error beacon.
  tunnel: "/monitoring",
  transportOptions: { fetchOptions: { credentials: "omit" } },

  // Replay is optional diagnostic work, kept out of the initial SDK bundle.
  integrations: [],

  tracesSampleRate: process.env.NODE_ENV === "production" ? 0.1 : 1.0,
  replaysSessionSampleRate: 0.1,
  replaysOnErrorSampleRate: 1.0,

  debug: false,
});

if (dsn) {
  // Recording a full DOM snapshot is expensive on slower phones. Begin
  // Replay after the visitor engages, outside the interaction's event task.
  // Error capture and tracing are initialized above from the first page load.
  const loadReplay = () => {
    window.removeEventListener("pointerdown", loadReplay);
    window.removeEventListener("keydown", loadReplay);
    const start = () => {
      void import("@sentry/replay")
        .then(({ replayIntegration }) => Sentry.addIntegration(replayIntegration()))
        .catch(() => { /* Error reporting remains active if Replay cannot load. */ });
    };
    if (typeof window.requestIdleCallback === "function") window.requestIdleCallback(start, { timeout: 3000 });
    else window.setTimeout(start, 0);
  };
  window.addEventListener("pointerdown", loadReplay, { passive: true });
  window.addEventListener("keydown", loadReplay);
}

export const onRouterTransitionStart = Sentry.captureRouterTransitionStart;
