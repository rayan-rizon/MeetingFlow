# Cloudflare security and email audit — 2026-10-09

Live settings inspected in the user's signed-in Safari Cloudflare dashboard for meetingflowapp.com.

## Security and crawler access

- Search, Agent, and Training AI bot policies all explicitly Allow (do not block).
- Bot Preference Sync off; live robots.txt allows public pages and excludes account/authentication paths.
- Bot Fight Mode off; AI Labyrinth off.
- Managed security ruleset and HTTP DDoS protection show Always active.
- Browser Integrity Check on; insecure JavaScript replacement on.
- Existing active custom rule blocks common secret-file probes: /.env, /.git, /wp-admin, /wp-login.php. No broad custom crawler, geography, or ASN blocking rule was present. No custom rate limits.
- Root homepage returned HTTP 200 without a detected challenge for ordinary, Googlebot, bingbot, GPTBot, OAI-SearchBot, ClaudeBot and PerplexityBot user agents. These are synthetic user-agent checks, not requests from each provider's verified IP ranges.
- /.env and /.git/config returned 403.
- HTTPS response includes HSTS (63072000 seconds with subdomains and preload), nosniff, and strict-origin-when-cross-origin referrer policy.
- No security settings needed changing. The existing targeted probe rule and default protections preserve access to public content.

## Email

- Resend domain verified; sending and receiving enabled. DKIM TXT and send-subdomain SPF TXT/MX verified. Tracking CNAME verified; open/click tracking disabled.
- Public root MX is inbound-smtp.ap-northeast-1.amazonaws.com, priority 10 (Resend receiving). DMARC is p=reject, sp=reject, adkim=s, aspf=s.
- Cloudflare Email Routing disabled, DNS not configured, no routing rules/destinations. Left unchanged because Resend owns inbound MX; enabling the competing routing setup would redirect receipt away from Resend.
- Resend delivery webhook enabled for sent, delivered, delivery_delayed, bounced, complained, failed and suppressed.
- Created and listed dedicated Resend inboxes: mail@meetingflowapp.com (general correspondence), support@meetingflowapp.com (support). Existing meeting@ inbox preserved. No personal forwarding destination configured. Inbox creation confirmed, but a fresh real inbound message to the new addresses was not sent during this audit.
- Application replies already target support@meetingflowapp.com.
- Shared sending quota at audit: 26/100 daily, 429/3000 monthly. Plan upgrades require the owner's billing decision.

## Cleanup

Removed nine superseded design screenshots and three task-specific temporary scripts. Preserved final centered preview, current generated HTML gallery, source/lockfiles, tests, delivery evidence, migrations, and unrelated local changes. Email node_modules is an ignored reusable build dependency, not a committed artifact.
