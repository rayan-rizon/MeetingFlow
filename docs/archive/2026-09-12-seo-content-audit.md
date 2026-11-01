# SEO Content Audit

## https://www.meetingflowapp.com

### Date: 2026-09-12

---

## SEO Health Score: 68/100 live, 84/100 after this source update

The live landing page has strong content depth, internal linking, schema, and a valid canonical. Its main blocker is crawlability: the deployed page currently returns `noindex, nofollow, nocache`, while `robots.txt` disallows the entire site. The source update makes normal production builds indexable by default while keeping development and preview builds closed.

The revised positioning targets the measured category demand for **AI meeting assistant** and uses **invisible on screen share** as the differentiator. Interviews remain one use case alongside sales calls, client meetings, team syncs, presentations, lectures, architecture reviews, and board meetings.

---

## On-Page SEO Checklist

### Title Tag

- Status before: Pass for length, needs work for meeting breadth
- Current live: "AI Meeting Assistant — No Bot, Invisible on Screen Share" (56 characters)
- Implemented: "Invisible AI Meeting Assistant for Every Call | Meeting Flow" (60 characters)
- Why: preserves the exact category phrase, adds the invisibility differentiator, signals broad meeting intent, and includes the brand.

### Meta Description

- Status before: Needs work
- Current live: 178 characters, likely to truncate in search results
- Implemented: "Get real-time answers, live transcription and meeting notes in Zoom, Teams, Meet and more. Meeting Flow stays invisible on screen share—no meeting bot." (151 characters)
- Why: fits the usual search-result range and communicates benefit, platforms, invisibility, and no-bot operation without keyword stuffing.

### Heading Hierarchy

- Status: Pass
- The page has one H1 and a logical H2/H3 hierarchy.
- Previous H1: "Real-time AI meeting assistant / Invisible on screen share"
- Implemented H1: "Invisible AI for every meeting"
- The primary keyword appears in the badge, metadata, opening paragraph, section copy, and structured data. The shorter H1 prioritizes memorability and the product difference.
- Supporting H2s now describe an AI assistant for every meeting instead of framing the product around interviews.

### Image Optimization

- Automated result: 17 images; 12 did not expose conventional alt text to the audit script.
- Assessment: Needs manual visual review before changing them because several landing-page visuals are decorative or simulated UI and should use empty alt text or be hidden from assistive technology rather than receive keyword-heavy alt text.
- Below-fold media should remain lazy-loaded where it conveys content.

### Internal Linking

- Status: Pass
- The live page exposes 35 internal links, including download, pricing, security, help, contact, and comparison paths.
- Anchor text is generally descriptive and supports both conversion and crawl discovery.

### URL Structure

- Status: Pass
- The canonical homepage URL is short, HTTPS, parameter-free, and self-referencing.

---

## Content Quality (E-E-A-T)

| Dimension | Score | Evidence |
|---|---|---|
| Experience | Present | Product UI replicas and detailed meeting workflows show how the desktop assistant behaves during calls. |
| Expertise | Present | The page explains system-audio capture, hybrid transcription, grounded responses, and screen-capture exclusion in concrete terms. |
| Authoritativeness | Weak | The page does not yet show independent reviews, named customer evidence, or reputable third-party mentions. |
| Trustworthiness | Present | HTTPS, privacy, security, contact, terms, refunds, pricing, and explicit audio-processing explanations are linked. Claims should continue to match shipped platform support. |

---

## Keyword Analysis

- Primary keyword: **AI meeting assistant**
- Search intent: Commercial / transactional
- Ubersuggest US snapshot (2026-09-12): about 4,400 monthly searches, $9.43 CPC, SEO difficulty 17.
- Differentiator: **invisible AI meeting assistant** has no measured US volume in the current snapshot, so it should support the primary term rather than replace it.
- Secondary phrases used naturally: real-time AI meeting assistant, invisible on screen share, AI meeting assistant without a bot, live transcription, meeting notes, Zoom AI assistant, Teams meeting assistant, Google Meet assistant, sales call AI assistant, private AI meeting assistant.

The live US SERP is led by established meeting-assistant and notetaker brands, while the results also include an AI Overview and People Also Ask block. Meeting Flow should compete on its distinct private-overlay/no-bot behavior, not imitate generic "AI notetaker" copy.

---

## Technical SEO

- Critical live issue: `noindex, nofollow, nocache` is rendered on the production page.
- Critical live issue: `robots.txt` currently returns `Disallow: /` and no sitemap reference.
- Implemented source behavior: normal production builds are indexable; development, Vercel previews, and explicitly disabled production builds remain closed.
- Protected routes remain excluded in `robots.ts`: admin, API, auth, dashboard, monitoring, password reset, and sign-in.
- Canonical: Present and correct.
- Sitemap: Present with 10 public URLs.
- Structured data: Organization, WebSite, SoftwareApplication, FAQPage, HowTo, and BreadcrumbList are present.
- Viewport: Present.
- Core Web Vitals: Not measured in this audit; no performance score is claimed.

---

## Content Gap Analysis

| Missing topic | Potential | Competition | Content type | Priority |
|---|---:|---:|---|---:|
| Invisible AI meeting assistant: how screen-share exclusion works | Medium conversion value | Low | Product guide | 1 |
| AI meeting assistant without a bot | Medium conversion value | Low | Comparison / guide | 1 |
| AI assistant for sales calls and client meetings | Medium | Medium | Use-case landing page | 2 |
| Private AI meeting assistant and on-device transcription | Medium | Medium | Security guide | 2 |
| Meeting Flow vs bot-based AI notetakers | Medium | Medium | Comparison page | 2 |

These deserve dedicated, useful pages only when the content can add real depth. Creating thin keyword variants would dilute authority.

---

## Featured Snippet Opportunities

- Added the visible FAQ question "What is an invisible AI meeting assistant?" with a concise definition suitable for a paragraph result.
- Keep answers factual and aligned with shipped behavior.
- Future guides can answer "Can an AI meeting assistant work without joining the call?" and "Can meeting AI stay hidden from screen share?" directly beneath question headings.

---

## Schema Markup

- Current: Strong coverage with six relevant schema types.
- Updated: SoftwareApplication description and feature list now reflect broad meeting use and broader grounding sources rather than résumé/job-description-first positioning.
- FAQPage automatically includes the new visible invisibility definition.
- Do not add Review or AggregateRating schema until genuine, visible customer review data exists.

---

## Prioritized Recommendations

### Critical

1. Deploy the source update and verify the production HTML, `X-Robots-Tag`, and `robots.txt` no longer block indexing.
2. Confirm the production environment does not explicitly set `NEXT_PUBLIC_SEO_INDEXABLE=false`.
3. Submit or refresh the sitemap in Google Search Console only after the deployed crawl signals are verified.

### High Priority

1. Build one authoritative guide for "AI meeting assistant without a bot" and link it from the homepage, security page, and comparison section.
2. Add verifiable customer evidence or case studies across multiple meeting types.
3. Inspect meaningful landing-page images manually and add descriptive alt text only where an image conveys information.

### Medium Priority

1. Create substantial use-case pages for sales calls, client meetings, and team meetings if product evidence supports them.
2. Measure Core Web Vitals on the deployed page and prioritize any failing LCP, INP, or CLS metric.
3. Recheck Ubersuggest and Search Console query data quarterly; do not rewrite headings around zero-volume variants without impression evidence.
