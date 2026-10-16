# Soniox balance monitoring — 2026-10-16

## Behavior and configuration

- `provider-balances` reads `GET https://api.soniox.com/v1/organization/balance` using the server-only `SONIOX_ORG_API_KEY` secret. Use an organization key for the same organization as the transcription project, with Balance permission enabled. A project key cannot call this endpoint.
- `SONIOX_API_KEY` remains the project key for transcription and month-to-date usage. The organization key is never sent to the project usage or transcription endpoints, or returned to the admin browser.
- Admin Telemetry displays the actual remaining prepaid funds. Balances below $10 are LOW, and exhausted balances are EMPTY. Failed autopay payments also show a warning. Detail copy shows autopay on/off.
- Invoice billing is not classified as exhausted just because prepaid funds are zero. Invalid/missing balances are not converted to zero. Missing or rejected organization credentials show SETUP REQUIRED, with clear configuration instructions.
- Actual recent stream-refusal evidence remains visible when the balance API is unavailable; an authoritative funded balance does not remain falsely empty after a top-up.
- Provider requests have an eight-second end-to-end deadline. A failed usage request does not hide a valid balance. Checks run when the admin page is requested/refreshed; no recurring automation or billing settings were changed.

## Verification

- 16 provider-balance tests passed: thresholds, exhaustion, invoice billing, autopay failures, malformed responses, missing/denied credentials, provider errors, credential isolation, usage failures and existing OpenRouter/Deepgram behavior.
- 46 web regression tests passed; TypeScript and targeted ESLint passed; the Next/OpenNext production deployment build passed.
- The user's replacement project key was installed in `SONIOX_API_KEY`. Soniox usage returned HTTP 200; organization balance returned HTTP 403 for that project key, confirming the required separation.
- The user's organization key was installed separately in `SONIOX_ORG_API_KEY`. The organization balance API returned HTTP 200 with $0.9019 available, autopay disabled, no exhausted-balance flag and no payment-error flag.
- No credential values were written to repository files or this report. Provider balances and Supabase secret settings were the only external data/settings changed; no payments, autopay settings, subscription rows or plan allowances were modified.
- Backend deployed: `provider-balances` in Supabase project `rapewbvtyyscdjrmpqxc`.
- Web Worker version: `1a367fa8-cd6a-4893-bbd1-72a8490dcf3c`.
- Live rendered verification: authenticated Safari admin Telemetry displayed Soniox `$0.902`, `LOW`, `Balance is below $10. Top up before live transcription stops. Autopay off.` OpenRouter and Deepgram still displayed their own independent balances/states.

## Provider documentation

- https://soniox.com/docs/api-reference/organization/get_organization_balance
- https://soniox.com/docs/guides/organization-api
