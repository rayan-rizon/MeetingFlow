# Meeting Flow keyword analysis and metadata implementation

Date: 10 October 2026. Market: United States, English. Research surface: Semrush in the user's Comet browser, through their existing Webtoolsbd access.

## Product understanding

Reviewed the native runtime, not just website copy: `docs/01-architecture.md`, `docs/02-runtime-flows.md`, `Sources/MeetingFlow/Services/AI/ScreenInsight.swift`, `Sources/MeetingFlow/Services/Report/MeetingReportService.swift`, and `Sources/MeetingFlow/Core/Models/MeetingReport.swift`.

Meeting Flow captures microphone and call audio, transcribes conversation, and streams suggested answers grounded in a saved profile, uploaded documents, conversation history, and screen context. Screen analysis understands code, slides, data, documents, designs, dashboards and diagnostics. Session reports use measured session facts; additional AI insights depend on plan eligibility. These are the useful benefits to lead with. The user confirmed the audience is individuals needing live answers during calls, including people in job interviews and freelancers on client calls. Team meetings and team syncs are not target positioning. Meeting Flow is not a note-taking app: all note-taking keyword targets are excluded, even when Semrush shows demand or low difficulty. Bot-free operation is a supporting detail.

The public download contract currently ships the macOS 14+ Apple silicon app. Windows 11 is coming soon (`web/lib/downloads.ts`). Local Whisper is an audio-transcription option, not fully offline AI answers. Do not target self-hosted AI, fully offline AI, meeting recording software, or hiring/HR candidate evaluation. Those intents do not describe the current product.

## Semrush evidence

The initially open Keyword Strategy Builder report for www.meetingflowapp.com (audit 106360) showed the following US monthly volumes and KD. These are the displayed report estimates, not guaranteed traffic or ranking outcomes. The report's refresh date was not shown.

| Keyword | US volume | KD | Intent | Decision |
| --- | ---: | ---: | --- | --- |
| ai powered meeting assistant | 2,900 | 69 | Commercial | Category variant; relevant but difficult |
| ai meeting assistant | 1,300 | 78 | Commercial | Homepage category; long-term, not an easy win |
| ai meeting tools | 90 | 70 | Informational | Too broad for primary targeting |
| ai meeting transcription tools | 30 | 61 | Commercial | Strong capability fit, still difficult |
| ai meeting recording software | 30 | 87 | Informational / commercial | Reject: audio is not archived as recordings |
| ai meeting assistant for mac and windows | 0 | 0 | n/a | No demonstrated demand; Windows not shipped |
| desktop ai meeting transcription software | 0 | 0 | n/a | No demonstrated demand; 0 KD does not prove easy ranking |

The report allocated the category cluster to /download. We deliberately assign the broad commercial category to the homepage and installation intent to /download, to avoid competing pages with identical primary intent.

## Current Keyword Magic results

After access recovered, the Keyword Magic Tool loaded US results for `ai meeting` and `ai interview`, with the displayed Updated column showing "1 month". These newer results supersede the saved Strategy Builder figures for implementation. The two surfaces disagree materially; preserve both observations rather than silently mixing snapshots. KD below is the standard KD column, not the Relevance score or personalized difficulty.

| Keyword | US volume | KD | Intent | Decision |
| --- | ---: | ---: | --- | --- |
| ai meeting assistant | 2,400 | 40 | Commercial | Homepage primary, updated source metrics |
| ai for teams meetings | 50 | 21 | Informational | Reject as acquisition target: user clarified this is not for team meetings |
| ai meeting transcription | 880 | 75 | Informational | Strong capability fit; difficult acquisition query |
| free ai meeting assistant | 90 | 72 | Commercial | Pricing secondary; not an easy win |
| ai interview assistant | 1,600 | 78 | Informational | Relevant use case, too competitive to lead the broad homepage |
| live interview ai | 480 | 49 | Commercial | Relevant live-assistance use case; separate intent from general meetings |
| best ai interview assistant | 210 | 41 | Commercial | Comparison intent; do not insert unsupported "best" claims |
| best ai for interviews | 70 | 17 | Commercial | Lower-difficulty comparison opportunity for a future evidence-based comparison page |
| ai interviewer | 1,300 | 26 | Informational | Reject despite low KD: automated interviewer / hiring intent does not match |

Research URLs: [meeting results](https://semrush.geotoolsbd.com/analytics/keywordmagic/?q=ai+meeting&db=us&type=all&mode=0&domain=meetingflowapp.com) and [interview results](https://semrush.geotoolsbd.com/analytics/keywordmagic/?q=ai+interview&db=us&type=all&mode=0).

The lower-difficulty Teams phrase was rejected after the user clarified product positioning. Calling platforms are compatibility details, not team-meeting acquisition targets. Visible copy now addresses individuals, job interviews and freelance client calls, with specific résumé/role and proposal/scope/pricing context examples. The shared FAQ schema inherits the same text. The competitor-price/stealth FAQ was replaced with a practical document-and-screen-context explanation. Comparison and hiring queries were not stuffed into product metadata. No SERP competitor review or personalized ranking forecast was completed, so these are relative keyword opportunities, not promises of easy rankings.

## Page ownership and copy

| Page | Primary intent | Supporting capability / query |
| --- | --- | --- |
| / | Personal AI assistant for live calls | Measured AI meeting assistant category; job interview assistance, freelance client calls, document/screen context, transcription and reports |
| /download | AI meeting assistant for Mac | Download, Apple silicon, macOS 14+ |
| /pricing | AI meeting assistant pricing | Free plan, plan limits, subscriptions, credit packs |
| /security | Private AI meeting assistant | Local Whisper transcription, audio privacy, cloud AI requests |
| /help | Meeting Flow setup | Permissions, missing transcripts, screen capture, troubleshooting |
| /contact | Meeting Flow support | Account access, billing, refunds, setup |
| /changelog | Meeting Flow updates | Release history, live-answer improvements, fixes |
| /privacy, /terms, /refunds | Brand/legal navigation | Accurate policy summaries; no acquisition keyword stuffing |

Platform, copilot and live-answer variants without measured figures remain capability-led editorial targets. They must not be described as proven low-competition opportunities. Interview assistance is included on the homepage alongside freelance client calls. A future dedicated use-case page should have substantive product guidance rather than repeating the homepage. The exact `real time ai assistant` seed returned no data in Keyword Magic; personal/freelance variants have no confirmed metrics and are not claimed as easy wins.

Titles and descriptions are unique and concise. Homepage search and social metadata use the same live-answer positioning; brand appears once. The hero, feature headings, download introduction, pricing introduction and first FAQ now support the metadata in visible text. FAQ structured data uses the same shared FAQ content.

Removed outdated Ubersuggest volume/difficulty claims, irrelevant self-hosted/offline-AI keyword associations, regional pricing wording, and the promise of a current Windows download. Google ignores meta keywords; visible content, title clarity, intent and useful pages are the implementation focus.

## Technical baseline

The skill's analyzer successfully fetched the live homepage before edits: index/follow, self canonical, social image, one H1, public robots.txt and sitemap with 10 URLs. Its image warning counts empty decorative alt text as missing; this is not evidence that nine meaningful images lack descriptions. Its word-count and heading extraction also include generated scripts/hidden animation content, so those automated totals are not treated as content quality evidence.

No DNS, security, cache, billing, authentication, download release switch or URL changes are included. Search Console submission, backlink authority, indexing status and ranking movement have not been verified.

## Search guidance

Google recommends descriptive, concise titles and unique relevant descriptions. Search snippets and title links can be rewritten and changes require recrawling; metadata is not an immediate ranking guarantee.

- [Google title link guidance](https://developers.google.com/search/docs/appearance/title-link)
- [Google snippet guidance](https://developers.google.com/search/docs/appearance/snippet)
- [Google does not use meta keywords for ranking](https://developers.google.com/search/blog/2009/09/google-does-not-use-keywords-meta-tag)

## Validation

Production build and ESLint passed. Local production HTML checks passed on all ten public routes for HTTP 200, title/description presence, brand exactly once, a single canonical, matching og:url, and one H1. Titles and descriptions are concise, with one brand suffix. Final homepage personal-assistant, job-interview and freelance-client copy was verified in the rendered browser. Shared FAQ and current macOS SoftwareApplication schema matched the copy. The social image returned HTTP 200. No browser console errors were observed after the final restart. Graphify was updated (AST only); existing native/generated-source parse warnings remain.

Implementation is local; no commit, push or deployment has been performed. Semrush access repeatedly loaded blank pages or redirected to the access provider, then recovered for the two Keyword Magic searches above. Only visible result metrics belong in the evidence tables.

## Positioning correction

Removed the remaining note-taking secondary keyword from `KEYWORDS.home`, removed note-taking candidates from the acquisition tables, and replaced ambiguous homepage examples with proposals/project documents. The changelog description refers to releases and live-answer improvements. Legal references to user-entered data and ordinary release-history labels are not acquisition keywords. No note-taking keyword is intentionally targeted in metadata or landing-page copy.
