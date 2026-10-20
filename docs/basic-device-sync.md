# Basic device sync

Starter, Pro and Premium accounts can sync profile text (including CV text, job descriptions, additional instructions and structured meeting context) and four shared preferences across macOS, Windows and `/dashboard/profiles` on the web. Prices and credit allowances are unchanged. Credit-pack purchases on Free do not enable sync.

Shared preferences: answer model, meeting audio language, key-line highlighting and the answer-ready sound. Microphone/device selection, permissions, window layout, authentication secrets, local model downloads, meeting history, transcripts, reports and audio are excluded. Active-profile selection stays on each device so changing a web editor does not switch an ongoing desktop meeting.

## Access and persistence

`billing_entitlement` is the server authority, including renewal/payment grace and expiry. Both RPCs enforce paid access. Clients have no direct table access. Records are account-scoped and removed by the auth-user deletion cascade. Profile creation claims an existing saved-profile slot in the same transaction; existing plan limits remain authoritative. A profile is limited to 512 KiB and account records plus metadata to 5 MiB. The last synced profile can be deleted (migration `20261020100100_allow_delete_last_synced_profile`); its content-free tombstone keeps other devices from restoring it. The desktop apps still keep at least one profile on the device, so a desktop whose cloud profiles were all deleted keeps working with its local profile instead of being left with none.

Desktop profiles remain protected in their existing local stores. Sync baselines and account-specific shared-preference copies use the same local protection. Free/lapsed accounts retain their local data, while cloud reads and writes pause. Cloud profile content is stored in the private Supabase database, not end-to-end encrypted; the privacy page discloses the changed storage boundary.

## Synchronization and conflicts

Desktop sync runs after account restoration, profile/preference changes (two-second debounce), activation and explicit **Sync now**. Web saves are explicit; **Refresh cloud data** fetches newer data while preserving an unsaved profile draft and its original revision. No permanent Realtime subscription or frequent polling is added. Pending web drafts remain in page memory; reload only after saving or discarding them.

The shared v1 wire format uses the Swift `UserProfile` camel-case fields, including `length`. Windows adapts its `ResponseLength` property and legacy `Detailed` value. An absent optional meeting context is normalized to an empty structured context.

Each record carries a server revision. Clients compare local data, their protected last-synced baseline and cloud data. An unchanged device accepts remote updates and deletion. Offline edits upload only when the cloud version still matches the baseline. Different concurrent edits or delete-versus-edit conflicts require **Keep this device’s versions / Use cloud versions** on desktop, or a field comparison and an explicit choice on the web. Server compare-and-swap prevents a write racing a newer cloud change. Content-free tombstones prevent deleted profiles from silently reappearing. A reviewed conflict may explicitly restore a profile, subject to current profile limits.

Fresh devices replace untouched placeholder profiles with the account’s cloud profiles; existing customized profiles are preserved or presented as conflicts. Native requests check the expected account after token refresh; web requests pin the checked account token before sending private text. Results from a prior account generation cannot replace the current account’s local state.

## Validation and rollout

- `swift test --filter 'BasicSyncTests|DefaultProfileIdentityTests|ProfileMutationContextTests'`
- `dotnet run --project windows/MeetingFlow.SyncTests` (real sync/profile/preferences code with transport, protection and dispatcher test doubles; does not prove WinUI/device behavior)
- `node web/scripts/test-basic-sync.mjs`
- Run `supabase/tests/basic_sync.sql` against an isolated migrated test database. Its synthetic account writes roll back. It exercises canonical billing, plan limits, isolation, revisions, tombstones, payload limits, storage quota, expiry and grants.
- Web TypeScript, ESLint and production build; browser save/reload and conflict resolution against an isolated PostgreSQL fixture.

Deploy `20261019222459_paid_basic_device_sync.sql` before releasing clients or the pricing copy. Run the SQL checks in staging, then a paid-account round trip between web and each native platform. Test a Free account and a lapsed paid account. Publish the web update with the revised privacy copy and release updated desktop builds; existing installed desktop versions do not sync until upgraded. No production deployment or desktop distribution is implied by local build/test results.

## Production rollout - 20 October 2026

All three database migrations are applied: `20261019222459`, `20261020090100` and `20261020100100`. The second returns HTTP 409 (`PT409`) for optimistic conflicts without PostgREST serialization retries; the third keeps that and drops the keep-one-profile check. The third had first been applied by hand under version `20261020004448`; that history row was repaired to match the repo on 20 October, after a rolled-back dry run showed the pushed function is identical to the live one. Live transactional SQL checks passed and rolled back. Eleven authenticated HTTP checks passed using disposable Free and Starter accounts, including all four shared preferences, profile edits, conflict rejection and denied direct table access.

Web deployment `aff7f120-2fff-4bbd-8b9b-b3a6dc796344` serves 100% traffic. Coding language and editable job-post URLs are omitted because they have no corresponding control in the released main Settings UI. Interview-only fields and non-interview meeting context follow the native conditions; client calls hide bullet/simple-language controls. Browser verification is pending because the browser tool reports access disabled. Mac distribution and Windows device proof are recorded separately below when available.

Mac beta `1.0.1-beta.5` (build 378, Apple silicon/macOS 14+) was built from source commit `153e9810`, signed, notarized and stapled. Both app and DMG passed Gatekeeper as Notarized Developer ID. The Sparkle public key matches beta 4; the generated archive signature was independently verified. Generated beta-feed history was merged with the existing feed before publishing, retaining versions 377, 372, 362 and 348 after new version 378.

The versioned R2 DMG and beta alias are published. A complete remote download matched SHA-256 `1cd24a5722257fa5b2b35d983fbbec503f25f076f40cf2fbf2dedb9d3195d6f8`; alias ETag and length match the versioned object (65,776,782 bytes). Website download version and beta feed were deployed together. Stable feed and stable DMG alias were not modified.

Final validation: 929 XCTest cases (54 environment-dependent skips, zero failures), six Swift Testing cases, six web sync tests, 52 Cloudflare regression tests, 18 Windows sync integration checks, production build/lint, transactional SQL checks and eleven live authenticated HTTP checks. Temporary QA accounts and credentials were deleted and cleanup verified. The Windows host remains unreachable (`No route to host`), so Windows installer publication and actual WinUI/device testing remain pending. Browser tools continued reporting Work settings access disabled, including after the user enabled access and the browser session was reset; no final live rendered screenshots or browser interaction proof is claimed. A real round trip between two physical desktop devices remains unverified.
