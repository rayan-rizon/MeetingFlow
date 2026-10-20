# Software adoption analytics

Admin → Software (`/admin/software`) reports downloads and desktop app presence
separately. User details include recent app versions. Periods are rolling 7, 30,
or 90 days; daily trends use UTC.

## Measurement contracts

- **Download requests:** GET handoffs through `/api/download/mac` or
  `/api/download/windows`, deduplicated by a random cookie per release for a
  sliding 30-minute window. Respects saved website analytics rejection; excludes
  HEAD, prefetch and known bot user agents. Direct artifact URLs and automatic
  updates are excluded. This cannot establish completed downloads or installs.
- **Opened the app:** distinct authenticated accounts with a native check-in.
  All-time reporting installation counts use random local UUIDs, separate from
  hardware-based abuse signals. Signed-out use, old releases, debug builds and test hosts are not counted.
- **Active app users:** accounts with a check-in in the selected interval.
  Updated apps check in after authentication/session restoration and every
  15 minutes while signed in and running; sign-out cancels the loop. Presence
  is not meeting time or continuous interaction. Failed check-ins retry at the
  next interval and never block authentication or meetings.
- **Completed a meeting:** distinct accounts with a recorded completed meeting
  session in the selected interval. Existing older-client sessions count here.
- **Versions in use:** current reported version/build of each installation that
  checked in during the interval. Daily rows preserve version history without
  double-counting upgraded installations in the distribution. Accounts using
  several platforms/versions can appear in multiple groups; group counts cannot
  be added to obtain unique users.
- **Requested download versions:** release metadata at the time of the request,
  from the server catalogue, not browser input. Missing metadata is reported as
  “Not reported.” This does not imply the account later ran that version.

No historical download/version data is invented. Website download requests
are aggregate, without account attribution. The overall download count and app
user count do not form an install conversion funnel.

## Storage and access

The migration adds `software_downloads`, `software_installations`, and
`software_activity_daily`. Tables use RLS and deny direct access to anonymous
and authenticated clients. A narrow authenticated RPC derives identity/time on
server, validates metadata, serializes writes per account, debounces updates for
five minutes, and caps each account at 50 installation IDs. Build/platform data
is app-reported descriptive metadata, never an authorization/entitlement input.
Only staff can read the aggregate RPC. Download writes use the existing
server-only service credential and IP rate limiter; raw IPs are not persisted.

The daily retention job removes download and daily activity details after
180 days. Installation first/last-seen summaries remain until account deletion.
Native data cascades on account deletion. No meeting content or hardware identifier is collected.

## Rollout

1. Apply `20261019212720_software_adoption_analytics.sql` through the normal
   migration release flow. Existing admin pages tolerate the missing RPC; the
   Software page shows setup-pending rather than false zero measurements.
2. Deploy the website with its existing server-only `SUPABASE_SERVICE_ROLE_KEY`
   and Cloudflare rate-limiter binding. The download redirect uses Cloudflare
   `waitUntil` to record in the background. Errors preserve installer delivery.
3. For Windows, publish using the updated release scripts. They validate the
   installer manifest/checksum and upload an immutable versioned Setup.exe.
   Set `NEXT_PUBLIC_DESKTOP_DOWNLOAD_WINDOWS` to that URL and
   `NEXT_PUBLIC_DESKTOP_WINDOWS_VERSION` to the matching release version before
   the website build. Keep the ship-readiness gate until release checks pass.
   macOS already uses an immutable versioned DMG and catalogue version.
4. Release the updated macOS and Windows apps through the usual signed release
   process. Existing installed builds cannot send new check-ins until updated.
5. Verify a real website handoff, native sign-in, restored session, later
   check-in, upgrade and sign-out on both platforms. Distinguish browser fixtures,
   SQL integration tests, source builds and these real-device production checks.

## Verification performed

Web regression tests cover catalogue-owned redirect destinations/version data,
download deduplication, aggregate-only download data, consent rejection, bot/HEAD/
prefetch exclusions, and installer delivery during analytics failures. SQL
integration tests (`supabase/tests/software_adoption.sql`) were run with the
migration in a transaction that was rolled back and checked for rollback. They
cover deduplication, upgrades, permissions, validation, account isolation and
anonymous/nonstaff refusal. No production schema or analytics data was retained
by those checks. Rendered fixture QA covers populated, empty and setup-pending
states, period navigation and 1440/390px layouts. macOS builds successfully.
Windows runtime and production telemetry are not yet verified.


## Production website rollout — 20 October 2026

Migration `20261019212720` was applied to the linked Meeting Flow project and
migration dry-run reports no pending migrations. The retention job is active
and analytics tables have RLS enabled. Production SQL integration checks passed
with their writes rolled back.

Website Worker version `efaf01d6-7683-447a-aec4-ff28daf2ffdc` is deployed at both
production domains. Its previous version was
`670d92ca-9889-47d8-a695-2f734a76e474`. Build-source hashes matched the reviewed
website inputs before deployment; unrelated native work was excluded.

Live verification confirmed the signed-in Software page, reporting-period
navigation and country flags in Users. HTTP and database checks confirmed the
macOS installer handoff, duplicate suppression, denied-consent/HEAD exclusions,
anonymous admin protection, and the existing Windows download gate. The exact
download test event and two local development/test-host installation records
were removed. Native collection now excludes debug builds and test hosts to
avoid reporting host-application versions. That guard builds on macOS.

This rollout deploys the website and database, not new desktop binaries. Real
native usage/version coverage requires the next distributed desktop releases;
Windows native runtime verification remains outstanding.
