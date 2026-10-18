# Meeting Flow: Sign in with Apple

## Ownership

This integration belongs only to Meeting Flow:

- Apple Developer team: `Z7X8K952S3` (verified against the Developer ID release certificate and `docs/release-macos.md`).
- Desktop bundle ID: `com.meetingflow.app`; browser OAuth uses a separate primary authentication App ID, `com.meetingflow.auth`.
- Supabase project: `rapewbvtyyscdjrmpqxc`.
- Apple Services ID: `com.meetingflowapp.web`.
- Signing key: `M393VFQV3R`, named `Meeting Flow Sign in with Apple`, scoped to the dedicated primary App ID.

Do not reuse or modify SnoreSense's identifiers, app groups, signing keys, email sources or Supabase configuration.
The local debug app can be signed by team `T794WDYF78`; that is not the release team's identity. The original `com.meetingflow.app` registration was rejected as unavailable, so this browser OAuth integration uses a separate authentication App ID without changing the shipped desktop bundle ID.

## Authentication flow

macOS opens an `ASWebAuthenticationSession`; Windows opens the system browser;
the web uses the existing cookie-based Supabase browser client. All three initiate
Supabase's Apple OAuth flow. Desktop requests retain a random PKCE verifier and
send only its S256 challenge; the existing callback exchanges the one-use code.
Bearer-token callbacks remain rejected. Google and Apple share the callback path.

This is browser-based Apple OAuth, so the macOS client does not require a native
Sign in with Apple entitlement or provisioning change. Apple configuration still
requires a primary App ID with Sign in with Apple enabled and an associated
Services ID. No signing key or Apple client secret is shipped in any app.

Apple's OAuth flow does not return the full name. Existing optional-name handling
and profile editing apply. The returned email may be an Apple relay address;
store and use it as returned. Never attempt to recover the hidden real address.
Users with a private relay address can have a different identity from an existing
email/Google account. Do not merge accounts, subscriptions or credits by guessed
email matches; account linking requires proof of ownership of both identities.

## Provider configuration

1. In the correct Apple Developer team, create the dedicated `com.meetingflow.auth` App ID and
   enable Sign in with Apple as a primary App ID.
2. Create the dedicated Meeting Flow Services ID. Enable Sign in with Apple and
   associate it with that primary App ID.
3. Configure these web domains and return URL:
   - Domains: `rapewbvtyyscdjrmpqxc.supabase.co`, `meetingflowapp.com`, `www.meetingflowapp.com`.
   - Return URL: `https://rapewbvtyyscdjrmpqxc.supabase.co/auth/v1/callback`.
   - The Apple return URL is the Supabase endpoint, not the app's custom scheme.
4. Create a dedicated Sign in with Apple key for Meeting Flow and download its
   `.p8` file to a secure local location outside the repository. Restrict access
   to the owner (`chmod 600`). Apple only allows the key to be downloaded once.
5. Use Node 22+ to configure the provider. The script reads the Supabase CLI's
   existing macOS Keychain token, or `SUPABASE_ACCESS_TOKEN` from the environment.
   It generates a signed client secret in memory, preserves existing redirect
   URLs and Google settings, and patches only Apple and the redirect allowlist.

```sh
node scripts/configure-apple-auth.mjs --check
node scripts/configure-apple-auth.mjs \
  --team-id Z7X8K952S3 --key-id APPLE_KEY_ID \
  --client-id com.meetingflowapp.web \
  --private-key-path /secure/path/AuthKey_APPLE_KEY_ID.p8
```

The second command is a dry run. Add `--apply` to save the configuration after
reviewing the identifiers. Never pass the private key or generated client secret
as command-line text. The script prints identifiers and expiry, never credentials.
It is explicitly restricted to Meeting Flow's team and Supabase project.

For private relay delivery, register only Meeting Flow's actual email source
domain/address in this team's Apple email communication configuration, including
the existing `support@meetingflowapp.com` sender. Verify SPF/DKIM alignment with
the sending provider and test a real hidden-email mailbox. Marketing consent and
unsubscribe are separate work; Apple login does not opt the user into offers.

## Rotation

The generated Apple client secret expires after 180 days. Rerun the same script
with the existing secure `.p8` key and `--apply` before expiry, then verify login.
The output records the exact UTC expiry. The long-lived `.p8` key itself is not
the expiring client secret. No recurring automation is installed by this change.

## Verification and release

```sh
swift test --filter OAuthPKCETests
node --test Tests/apple-auth-config.test.mjs
cd web
npm run test:cloudflare
npm run build
```

Run the Windows `OAuthRegressionTests` on Windows. XML parsing and macOS source
checks do not prove WinUI compilation or Windows callback activation.

Before release, verify both new and returning Apple users, Share My Email and
Hide My Email, cancellation, logout/relogin, and a real PKCE code exchange on
each desktop platform. On web, confirm a requested billing plan survives login
and external callback destinations are rejected. Prove real relay-mail delivery
separately. Reaching Apple's sign-in screen alone does not prove session creation.

## Verification status (2026-10-18)

- macOS builds, signs and launches through `./script/build_and_run.sh --verify`.
- All 10 `OAuthPKCETests` pass, including both providers and callback rejection tests.
- All 52 web Cloudflare/auth tests pass; the Next.js production build and focused ESLint check pass.
- Both signing-key/client-secret tests pass, including ES256 signature verification and invalid-key rejection.
- Local web and macOS UI show the Apple action. Browser cancellation returns a safe retry message and retains the billing plan in the destination.
- Windows XAML parses and its Apple command/accessible label are checked. Windows compilation and runtime tests are pending because the Windows host is offline.
- Production Supabase Apple provider is enabled with client ID `com.meetingflowapp.web`. Apple returns a valid 302 authorization redirect, and the local web button reaches Apple's branded Meeting Flow sign-in page. A real Hide My Email sign-in completed successfully and landed on the authenticated Meeting Flow dashboard. No SnoreSense settings were changed.
- The private key is stored outside the repository in `~/.config/meetingflow/apple/`, with owner-only folder/file permissions. The generated client secret expires on `2027-04-16T14:21:39Z`; rotate before expiry.
- Apple private relay now lists `support@meetingflowapp.com` with SPF passed. This proves Apple accepted the sender registration; a real relay mailbox delivery test is still separate.
- No commit, push, or web/desktop deployment is claimed yet.

## References

- [Supabase Apple OAuth](https://supabase.com/docs/guides/auth/social-login/auth-apple)
- [Apple web configuration](https://developer.apple.com/help/account/capabilities/configure-sign-in-with-apple-for-the-web/)
- [Apple private email relay](https://developer.apple.com/help/account/capabilities/configure-private-email-relay-service/)
