# Calendar integration

Meeting Flow shows today's meetings and starts each one with the right setup.
Two sources feed it, and either works alone.

| Source | Where it runs | Setup |
|---|---|---|
| **This Mac** (EventKit) | macOS only, on-device | None. macOS asks for Calendar access the first time. |
| **Google Calendar / Outlook** | Supabase Edge Functions | The one-time setup below. |

Both are **read-only**. Provider refresh tokens are encrypted and stay on the
server; the apps only ever receive a list of today's events.

## How the cloud flow works

```
app ──POST calendar-oauth {action:"start"}──▶ signed state + provider URL
app ──opens URL in ASWebAuthenticationSession──▶ Google / Microsoft consent
provider ──GET calendar-oauth?code&state──▶ function exchanges the code,
                                            encrypts the refresh token,
                                            stores it, 302 → meetingflow://calendar?status=connected
app ──POST calendar-events {from,to}──▶ normalised events (tokens never leave the server)
```

- `calendar-oauth` has `verify_jwt = false` (see `supabase/config.toml`) because
  the provider's redirect carries no Authorization header. The GET path trusts
  only the HMAC-signed, 10-minute `state`; the POST path checks the user's JWT.
- `calendar-events` keeps JWT verification on and is throttled to one call per
  5 s per user.
- Deleting the account cascades to `calendar_connections`. Disconnecting revokes
  the token at Google; Microsoft has no per-user revoke endpoint, so only our
  copy is deleted (the user can also remove the app at
  <https://account.microsoft.com/privacy/app-access>).

## One-time setup

### 1. Secrets

```bash
# 32 random bytes, base64: encrypts refresh tokens (AES-256-GCM)
openssl rand -base64 32      # → CALENDAR_TOKEN_KEY
# any long random string: signs the OAuth `state`
openssl rand -base64 48      # → CALENDAR_STATE_SECRET

supabase secrets set \
  CALENDAR_TOKEN_KEY=... CALENDAR_STATE_SECRET=... \
  GOOGLE_CALENDAR_CLIENT_ID=... GOOGLE_CALENDAR_CLIENT_SECRET=... \
  MICROSOFT_CALENDAR_CLIENT_ID=... MICROSOFT_CALENDAR_CLIENT_SECRET=...
```

**Back up `CALENDAR_TOKEN_KEY`.** If it is lost, every stored token becomes
unreadable and every user must reconnect. A provider whose two variables are
unset is simply not offered in the app.

### 2. Google

1. Google Cloud Console → a project → **APIs & Services → Library** → enable
   **Google Calendar API**.
2. **OAuth consent screen** → External. Add the scope
   `https://www.googleapis.com/auth/calendar.events.readonly` (plus `openid`,
   `email`). This is a *sensitive* scope: Google requires app verification
   (privacy policy URL, homepage, a demo video of the consent flow). Until it is
   verified the app works for up to 100 listed test users and shows an
   "unverified app" warning. **Start verification early; it takes weeks.**
3. **Credentials → Create OAuth client ID → Web application.** Authorized
   redirect URI: `https://<project-ref>.supabase.co/functions/v1/calendar-oauth`.

### 3. Microsoft

1. Entra admin center → **App registrations → New registration**.
   Supported account types: *Accounts in any organizational directory and
   personal Microsoft accounts*.
2. Redirect URI (Web): `https://<project-ref>.supabase.co/functions/v1/calendar-oauth`.
3. **API permissions → Microsoft Graph → Delegated:** `Calendars.Read`,
   `offline_access`, `openid`, `email`. None needs admin consent, but some
   organisations block user consent; those users must ask their IT admin.
4. **Certificates & secrets → New client secret** (it expires; put the expiry
   in a calendar). Complete **Publisher verification** to avoid the
   "unverified" label.

### 4. Deploy

```bash
supabase db push --dry-run     # check first: this repo's migrations have drifted before
supabase db push
supabase functions deploy calendar-oauth calendar-events
```

`supabase/config.toml` keeps `verify_jwt = false` on `calendar-oauth`; confirm
the dashboard still shows it after deploying.

## Before launch

- **Privacy policy.** Say that Meeting Flow reads calendar events (title, time,
  attendees, location/notes for join links) to show and start meetings; that it
  keeps only an encrypted refresh token, not events; and that the use of Google
  data follows the Google API Services User Data Policy, including the Limited
  Use requirements. Google checks this wording during verification.
- **Stealth Mode.** The 5-minute reminder is drawn inside the overlay, which
  Stealth Mode hides from screen sharing. Do not replace it with a system
  notification: those are visible on a shared screen.

## Known limits

- Google: the account's **primary** calendar only. Secondary calendars need a
  `calendarList` call and a picker.
- Microsoft: the default calendar only (`/me/calendarView`).
- Windows shows Google and Outlook meetings in the Meetings sidebar (`TodayMeetingsStrip`), with the
  same Start prefill, refresh and empty states. It has no on-device calendar source, so only connected
  accounts appear. The Windows code builds (MSBuild, x64) and its calendar tests pass (2026-10-20), and
  the app starts with it. Still to look at once with a connected account: the Meetings sidebar and the
  overlay reminder banner (`CalendarReminderCenter` in `Services/Calendar/CalendarInsights.cs`).
- Polling every 5 minutes and on app activation. Push notifications
  (Google watch channels, Graph subscriptions) would need a public webhook and
  renewal jobs; not worth it for a desktop app that polls cheaply.

## Setup record and pitfalls (2026-10-19)

Deployed to project `rapewbvtyyscdjrmpqxc`:

| Piece | Where |
|---|---|
| Migration | `20261019120000_calendar_connections.sql` |
| Functions | `calendar-oauth` (`verify_jwt = false`), `calendar-events` |
| Google | Cloud project `meeting-flow-489418`, client "Meeting Flow Calendar" (separate from the sign-in client "Meeting Flow Auth"); scopes `calendar.events.readonly`, `userinfo.email`, `openid` |
| Microsoft | Entra app "Meeting Flow Calendar" in the *Default Directory* of the owner's personal account; multi-tenant + personal accounts |

Pitfalls found while connecting:

- **Microsoft: copy the Application (client) ID, not the Object ID or the
  Directory (tenant) ID.** All three are GUIDs. The wrong one gives
  `unauthorized_client: The client does not exist or is not enabled for
  consumers`. The right one is labelled "Application (client) ID" on the app's
  Overview, and appears as `appId` in the manifest.
- A fake-code probe of the token endpoint cannot tell a good client secret from
  a bad one (both fail on the code first). Only a real sign-in proves the
  secret. Probe `…/consumers/oauth2/v2.0/authorize?client_id=…` instead to
  prove the *client ID* is accepted for personal accounts.
- **Historical setup (2026-10-19): Google was in Testing mode.** Only listed test users could connect,
  with refresh tokens expiring after 7 days. On 2026-10-22 the app was moved
  to production and verified branding was published; sensitive calendar scope
  verification remains pending (see below).
- The sign-in page and macOS permission prompt cannot be hidden from screen
  sharing, so the app refuses to open them while Stealth Mode is on.
- Debug builds only: `meetingflow://debug/calendar-connect?provider=google|microsoft`
  starts a real sign-in (it turns Stealth off; turn it back on with
  `/debug/stealth?on=1`), `/calendar-refresh` re-reads connections and events,
  `/seed-calendar` shows sample meetings without touching a calendar.

## Removing the "unverified" warnings

Both screens say "unverified" for different reasons, and neither is a bug.

### Google: "Google hasn't verified this app"

**Live update (2026-10-22):** The Google project is now **In production**.
The Meeting Flow name, 120×120 orange app logo, homepage, privacy policy,
and terms links were saved, branding verification passed, and the verified
branding was published. Google confirms: "Your branding has been verified and
is being shown to users." Search Console confirms verified ownership of
`meetingflowapp.com`. No redirect URI or Supabase hostname change was needed.

Browser verification: fresh requests from the website's Google login button
and the Calendar client's authorization endpoint both show **Meeting Flow**
and its logo on Google's account chooser. Website login returned to the
dashboard. The Calendar check was an authorization-screen preview only;
no calendar permission was granted or token exchange/event fetch tested.
Calendar still shows Google's unverified-app warning after account selection
because sensitive-scope data access verification is separate and remains pending.
The submission form explicitly requires a scope justification and YouTube demo
video; Confirm is disabled without them. No data-access review was submitted.

Draft scope justification (912 characters; saved here, not in Google because the
form requires the video URL before it can save):

> Meeting Flow is a desktop meeting assistant. When a user explicitly connects Google Calendar, calendar.events.readonly reads upcoming events from their primary calendar to show today’s meetings, join links, and a five-minute reminder. Starting a meeting can use its title, agenda and attendees to prefill meeting context. An optional paid feature can send a limited event title, duration, attendee count and company domains for AI meeting-type classification, only after user opt-in. Free/busy access cannot supply titles, agenda, attendees or join links. We do not create, modify or delete calendar events, so broader calendar write scopes are unnecessary. Refresh tokens are encrypted on the server; disconnect deletes the stored token and revokes Google access. Google data is not sold or used to train general AI models. Our privacy policy describes calendar processing and the Google Limited Use commitment.

Original setup checklist (branding and production steps are now complete):

1. **Branding** (Google Auth Platform → Branding): app name "Meeting Flow", a 120×120 logo,
   support email, home page `https://www.meetingflowapp.com`, privacy
   `https://www.meetingflowapp.com/privacy`, terms `…/terms`.
2. **Authorized domain.** Add `meetingflowapp.com` and verify it in Google Search Console
   (a DNS TXT record). The current Supabase redirect domain was accepted by Google's
   automated brand verification. A custom auth domain is optional for this branding fix.
3. **Privacy policy.** The draft in `web/app/(site)/privacy/page.tsx` has the calendar
   section and the Limited Use sentence Google requires. It must be live before you submit.
4. **Publish** the app (Audience → Publish app), then **submit for verification**
   (Verification Center). For the sensitive scope `calendar.events.readonly` Google wants:
   why the app needs it, and an unlisted YouTube demo showing the full consent flow
   (client ID visible in the URL bar), then the feature using the data. A sensitive scope
   needs no paid security assessment (that is only for restricted scopes). Review
   typically takes days to a few weeks.
5. Until verified: the warning stays, and the lifetime user cap is 100.

### Microsoft: "unverified publisher"

Caused by a missing **verified publisher**, which needs a Microsoft Cloud Partner Program
account for a legal business, with the app's Entra tenant linked to it and a verified
custom domain matching the publisher domain. It is a business-identity process, not a
setting. What you can do without it: fill **Branding & properties** (name, logo, home page,
terms and privacy URLs) so the consent screen looks like Meeting Flow. Personal
Microsoft accounts can still connect to an unverified app; some company tenants block
unverified apps, and those users need their admin to approve.

## Refresh and sync

The app refreshes on launch, when it becomes active, whenever Calendar changes, and every
5 minutes. The Today header also has a refresh button and shows when it last updated; a
failed cloud refresh keeps the last good list and says "Couldn't refresh". The server
allows one cloud call per 5 seconds per user; an early press is treated as "just updated".

The refresh arrow turns one eased circle per refresh (never swapped for a spinner), and the list is rebuilt only when what it shows changes, so a refresh that finds the same meetings changes nothing on screen.

## Plans and privacy

- **Free for everyone:** the Today list, Start, refresh, and the 5-minute reminder.
- **Paid plans (smart prep):** the meeting's kind on each card, the company and agenda Start puts on
  your profile, and the "credits cover ~X of Y min" warning. The gate is `CalendarSmartPrep`
  (macOS) / `CalendarSmartPrep` in `CalendarMeeting.cs` (Windows). It stays locked until the plan has
  loaded, so a paying user never sees the free layout flash.
- **Where Start puts the company:** for an interview it is the profile's Target Company. For every other
  mode it is a line, `Other party's company: …`, at the top of the meeting context's Reference facts,
  which the user can read and edit in that mode. Each Start replaces that line, and an event with no outside
  company removes it, so one meeting's company never reaches the next meeting's prompt or the next interview.
  The company is also a live-transcription keyterm in either place.
- **Rules first, AI only if asked.** The kind comes from keywords in the title and from who is invited;
  the company comes from attendee email domains. Both run on the device. For an event the rules are
  unsure about (no keyword in the title: `CalendarMeetingHeuristics.guess` says `.invitees` or `.none`),
  an optional AI second opinion can be turned on from the Today menu ("Use AI for unclear meetings").
  It is off by default, paid plans only, and says what it sends before the first use.
- **What the AI call sends:** the title (cut to 120 characters), the length, the number of other
  invitees, and up to five company domains (not their own, not free-mail). Never names, addresses,
  notes, locations or links (`CalendarMeetingTypeAI.userPrompt`, with a test that checks this). The
  reply must be exactly one label (`interview`, `meeting`, `client_call`, `presentation`,
  `brainstorming`, `casual`, `other`); anything else is ignored, which also blunts prompt injection
  from a hostile invite. A firm title keyword is never overridden. Answers are kept in memory per
  event and title, cleared when it is turned off or the user signs out; a failed request waits 10
  minutes. It goes through the existing `ai-proxy` `openrouter_generate` route at background
  priority with 8 output tokens, so it is metered like any other request, at a fraction of a credit.
- **Google's Limited Use** allows sending Google data onward to give a user-facing feature the user
  asked for, and forbids using it to train general models; the privacy text says both. If a Google
  reviewer asks about the AI call, this is the answer, and "off by default, opt-in" is the point.
- The agenda reaches the AI the way anything on the profile does, when the user starts that meeting.
- **Windows** matches the Mac feature for feature: list, Start, refresh (with the same sweep line and
  done check), the 5-minute reminder banner in the overlay, and for paid plans the kind label, prefill
  and credit warning. Differences: rows in the Meetings sidebar instead of cards; Google and Outlook
  only (no on-device calendar); the AI fallback behaves the same; the credit warning uses the product's mixed per-minute estimate for
  every engine, where the Mac refines it per engine.
