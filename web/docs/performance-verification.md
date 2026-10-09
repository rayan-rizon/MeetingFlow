# Website performance verification — 2026-10-09

Production: https://www.meetingflowapp.com

Cloudflare Worker version `97b07a9e-ce6c-4249-8240-238d759c5ab6` was independently confirmed at 100% traffic with `wrangler deployments list --json`.

## Lighthouse results

Lighthouse 13.5.0, installed outside the repository, Chrome headless, default simulated mobile throttling and desktop preset. Audits were run sequentially against the live production homepage; browser storage was reset by Lighthouse. No performance measurements were taken while builds or browser interaction tests were running.

| Metric | Before, mobile run 1 / 2 | After, mobile run 1 / 2 | Before → after, desktop |
| --- | --- | --- | --- |
| Performance | 52 / 44 | 75 / 73 | 84 → 94 |
| FCP | 2.1 s / 3.3 s | 2.0 s / 1.9 s | 0.5 s → 0.5 s |
| LCP | 8.1 s / 7.8 s | 6.0 s / 5.5 s | 1.8 s → 1.5 s |
| Total blocking time | 720 ms / 740 ms | 80 ms / 250 ms | 230 ms → 0 ms |
| CLS | 0 / 0 | 0 / 0 | 0 → 0 |

Both full audits retained accessibility 96, best practices 100 and SEO 100. Scores vary across runs; the mobile two-run average improved from 48 to 74. These are laboratory results, not field Core Web Vitals or physical-device measurements. Mobile LCP remains above 2.5 seconds; the page is faster but does not yet meet every mobile Core Web Vitals target in this test.

Mobile full-audit JavaScript transfer fell from 444,760 to 398,413 bytes; total transfer fell from 954,340 to 844,870 bytes. JavaScript execution fell from 2.6 to 0.8 seconds in those runs. These are browser payload measurements, separate from Worker upload size.

## Changes

- Static comparison, closing CTA, feature copy and visual markup are rendered through Server Components. Small client boundaries retain BorderBeam/ThinkingOrb effects, while FeatureStory retains its existing scrolling interaction and server-rendered content slots.
- Offscreen scroll reveals prepare as their sections approach within 600 pixels of the viewport. SplitText loads on demand; GSAP context cleanup and observer disconnection preserve route changes and motion preference changes. If the optional module cannot load, authored content remains visible.
- Hero headline and description render immediately. The rotating headline, button/badge rise, hero tilt, smooth scrolling and section reveals remain.
- Below-fold portraits and comparison logo no longer preload. Local feature images and portraits use content-hashed static imports. All eight live raster image responses returned successful image content with immutable caching; image contents and layout are unchanged. No paid Cloudflare image binding was added.
- Replay is a separate dynamic bundle, initialized at idle after the first pointer or keyboard interaction. Error capture and tracing remain active from initial load; sampling settings are unchanged. Replay no longer includes the initial period before that interaction, and network failure of the optional bundle does not disable error reporting.

## Verification

- Production OpenNext build, TypeScript, ESLint and `git diff --check` passed.
- All 19 existing Cloudflare auth/cache/security tests passed.
- Live Chrome checks passed at 1440×1000 and 390×844: real homepage with nine sections, no error screen, no horizontal overflow, menu open/close, comparison anchor and FAQ expansion. All 18 measured section text/height pairs exactly match the pre-change production baseline.
- Normal-motion Chrome checks passed at desktop and mobile widths: section entrances, desktop active feature stage, anchor jumps and reduced-motion preference toggling, with no page errors.
- Reduced-motion hero screenshot comparison differs by only 41 pixels out of 1,440,000 desktop pixels and 329,160 mobile pixels. Dynamic effects and in-flight transitions prevent claiming the entire page is pixel identical.
- Live HTTP checks confirmed eight hashed images return immutable caching.
- Live Replay lifecycle check confirmed the Sentry client exists before interaction, Replay and its chunk are absent initially, and Replay is registered after interaction; no page errors occurred. This verifies browser initialization, not receipt of events in the Sentry dashboard.
- Graphify AST update completed after source changes.

## Evidence and reproduction

Full reports: `/tmp/mf-before-mobile.report.html`, `/tmp/mf-before-desktop.report.html`, `/tmp/mf-after-mobile.report.html`, `/tmp/mf-after-desktop.report.html`; matching JSON files are alongside them. Repeat mobile reports are `/tmp/mf-before-mobile-2.json` and `/tmp/mf-after-mobile-2.json`. Temporary files can be removed by the OS.

Browser evidence: `/tmp/mf-after-ui.json`, `/tmp/mf-after-motion.json`, `/tmp/mf-after-http.json` and `/tmp/mf-after-replay.json`. Screenshots use `/tmp/mf-after-*` filenames.

```sh
# Use Node 24, and run desktop and mobile sequentially.
npx --yes lighthouse@13.5.0 https://www.meetingflowapp.com --chrome-flags="--headless --no-sandbox" --output=json --output=html --output-path=/tmp/mf-mobile
npx --yes lighthouse@13.5.0 https://www.meetingflowapp.com --preset=desktop --chrome-flags="--headless --no-sandbox" --output=json --output=html --output-path=/tmp/mf-desktop
```

At the time of this verification, these changes were uncommitted and no Git push had been performed. Existing unrelated working-tree changes were preserved.

## Mobile follow-up — 2026-10-09

Final production Worker version: `07d5fe58-d995-4d08-8f2f-12dc9b544013`, independently confirmed at 100% traffic. This supersedes the version at the top of this report.

### Retained changes

- Touch devices use native browser scrolling. Desktop wheel smoothing loads after typography. Menu locking, anchor navigation and route navigation work before the optional scrolling library loads; reduced-motion navigation remains immediate.
- The header progress indicator uses a passive scroll listener and a single animation frame, with the scroll extent updated on resize/layout changes. It no longer imports GSAP.
- Landing scroll effects load after fonts settle, and on touch devices only when scrolling starts. Feature story effects prepare near their section. Server-rendered content stays readable if optional imports fail; effect cleanup and motion preference changes remain supported.
- Border/orb effects load near the viewport. Their static content and reserved orb dimensions render immediately. The hero replica retains its interactions.
- Instrument Sans no longer includes an unused width axis: its Latin font file falls from 57,100 to 29,904 bytes, retaining the authored normal width. All first-screen font preloads remain enabled.
- The static footer is a Server Component.
- Pricing digit reels retain identical server/client markup. CSS disables transitions for reduced-motion visitors, fixing the hydration mismatch observed during mobile navigation without changing prices or billing behavior.

### Final live Lighthouse measurements

Same Lighthouse 13.5.0 methodology as the first pass, run sequentially without builds or other browser tests running.

| Metric | Previous production, mobile 1 / 2 | Final production, mobile 1 / 2 | Previous → final, desktop |
| --- | --- | --- | --- |
| Performance | 75 / 73 | 76 / 72 | 94 → 95 |
| FCP | 2.0 s / 1.9 s | 1.9 s / 1.8 s | 0.5 s → 0.5 s |
| LCP | 6.0 s / 5.5 s | 4.8 s / 6.3 s | 1.5 s → 1.5 s |
| Total blocking time | 80 ms / 250 ms | 250 ms / 230 ms | 0 ms → 0 ms |
| CLS | 0 / 0 | 0 / 0 | 0 → 0 |

Final accessibility remains 96, best practices 100 and SEO 100 in all three audits. The full mobile run reports JavaScript transfer of 340,817 bytes versus 398,413 previously (14.5% less), and total transfer of 752,325 versus 841,396 bytes (10.6% less). These are browser transfer measurements, not Worker upload size.

The mobile score averages are unchanged across these two-run samples. The LCP result varies substantially, so this pass does **not** establish a consistent mobile Lighthouse score/LCP improvement or a blocking-time reduction. The verified benefits are fewer initial bytes, less eager effect initialization, native touch scrolling and the reduced-motion hydration repair. The hero description remains the mobile LCP element; slow-mobile rendering is still a bottleneck. No physical-device or field Core Web Vitals claim is made.

### Rejected experiments

Global Next.js `experimental.inlineCss` was tested locally and on production, then removed. A local score of 80 did not hold consistently on production (77 / 72). It also increased compressed Worker upload from about 2.9 to 7.1 MiB and prevented independent stylesheet caching. It is absent from the final configuration and final build; external immutable stylesheets remain. Suppressing grain/filters was tested only as a diagnostic and was not retained. The site's visual design remains intact.

### Final verification and evidence

- OpenNext production build (including `.open-next/worker.js`) and TypeScript passed; ESLint and `git diff --check` passed. All 19 existing Cloudflare security/cache/auth tests passed. Graphify AST update completed.
- Final live reduced-motion checks passed at 1440×1000 and 390×844: nine homepage sections, menu, comparison anchor, FAQ and no horizontal overflow or page errors. All 18 section text/height pairs exactly match the first-pass production UI baseline.
- Live touch checks cover 320×640, 390×844, 430×932 and 844×390 landscape, including delayed fonts, early anchor interaction, menu scroll lock/Escape, native scrolling, Pricing navigation and browser Back.
- Normal-motion checks pass after waiting for visible, settled headings (an initial fixed 1.7-second assertion sampled an in-flight entrance while browser tests ran concurrently). They cover section entrances, desktop feature stage, anchor jumps and switching reduced-motion preferences. Client navigation through `/pricing`, `/download`, `/help` and `/` retains styles and layout. Pricing monthly/annual toggles pass with both motion preferences.
- Live hashed image caching and Sentry/Replay lifecycle checks remain covered; this verifies browser initialization, not event receipt in Sentry.

Final reports: `/tmp/mf-mobile-optimized-mobile.report.html`, `/tmp/mf-mobile-optimized-mobile.report.json`, `/tmp/mf-mobile-optimized-mobile-2.json`, `/tmp/mf-mobile-optimized-desktop.report.html`, `/tmp/mf-mobile-optimized-desktop.report.json`.

Final browser evidence uses `/tmp/mf-mobile-optimized-*`: `ui.json`, `motion.json`, `touch.json`, `replay.json`, `http.json` and screenshots. The deployment snapshot is `/tmp/mf-mobile-optimized-deployments.json`. Rejected inline-CSS reports use `/tmp/mf-round2-final-live-*` and are not the final deployment. Temporary artifacts can be removed by the OS.

At the time of this verification, these changes were uncommitted and no Git push had been performed. Unrelated existing changes were preserved.

## Committed release and Google PageSpeed Insights

Code commit `8e2c100c8d22ec3c0a8808948a8460cbc40d1fff` was pushed to `origin/main`. Cloudflare Workers Builds check succeeded for that exact commit (build `039d6ea8-5bad-4b3a-a00d-90a7f19a25b3`). Worker version `40d09ace-0bd7-4bd7-96a6-5809ea4293fa` was independently confirmed at 100% traffic. The deployed homepage passed the desktop/mobile layout, menu, anchor and FAQ checks without page errors or horizontal overflow. Unrelated email/Supabase working-tree changes were left uncommitted.

Google-hosted PageSpeed Insights tested the deployed production homepage at October 9, 2026, 15:48 GMT+6. This is a separate Google server run, not the local Lighthouse runs above.

[Mobile PageSpeed report](https://pagespeed.web.dev/analysis/https-www-meetingflowapp-com/928k03kgit?form_factor=mobile) · [Desktop PageSpeed report](https://pagespeed.web.dev/analysis/https-www-meetingflowapp-com/928k03kgit?form_factor=desktop)

| Metric | Mobile | Desktop |
| --- | --- | --- |
| Performance | 81 | 99 |
| Accessibility | 96 | 96 |
| Best practices | 100 | 96 |
| SEO | 92 | 92 |
| FCP | 1.9 s | 0.5 s |
| LCP | 4.1 s | 0.7 s |
| Total blocking time | 180 ms | 60 ms |
| CLS | 0 | 0 |
| Speed index | 4.3 s | 1.2 s |

Mobile used an emulated Moto G Power, slow 4G throttling, Lighthouse 13.5.0 and HeadlessChromium 153.0.8010.36. Desktop used the desktop preset. PageSpeed showed **No Data** for real-user experience; these are lab measurements and do not establish field Core Web Vitals.

Remaining findings:

- Mobile LCP remains above the good threshold. PageSpeed flags render-blocking stylesheets (150 ms estimated savings), unused JavaScript (65 KiB), main-thread work (3.7 s) and DOM size. The design was preserved; no new changes were made just to increase this score.
- Google reported HTTP 503 when requesting `robots.txt` in both audits, reducing SEO to 92. The desktop audit also logged a 503 for `/pricing?_rsc=tXyZJ52UQVBCVsD3`, reducing best practices to 96. Follow-up requests from this machine returned 200 for `robots.txt` and for the pricing request with real RSC/prefetch headers (`text/x-component`, private/no-store). This does not reproduce or resolve the Google-side failures; their cause remains unconfirmed. No Cloudflare security rule was weakened to mask an audit failure.
- `llms.txt` was reported as 503 by Google; the follow-up returned the expected 404 because this optional resource does not exist.

Saved screenshots/text: `/tmp/mf-google-pagespeed-mobile.png`, `/tmp/mf-google-pagespeed-desktop.png`, matching `.txt` snapshots. HTTP follow-up evidence: `/tmp/mf-pagespeed-http-followup.json` and `/tmp/mf-pagespeed-rsc-followup.json`. Deployment evidence: `/tmp/mf-pushed-deployments.json`. Temporary files may be removed by the OS; the linked PageSpeed reports are the shareable results.
