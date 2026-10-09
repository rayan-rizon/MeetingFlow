import {
  escapeHtml,
  renderEmailDocument,
} from "../supabase/functions/_shared/email-layout.ts";
import { renderLifecycleEmail } from "../supabase/functions/_shared/lifecycle-email.ts";
const auth = [
  {
    kind: "confirmation",
    subject: "Confirm your Meeting Flow email",
    heading: "Confirm your email address",
    body:
      "Thank you for creating a Meeting Flow account. Confirm your email address to finish setting up your account.",
    label: "Confirm email address",
    url: "{{ .ConfirmationURL }}",
    note:
      "If you did not create this account, you can safely ignore this email.",
  },
  {
    kind: "recovery",
    subject: "Reset your Meeting Flow password",
    heading: "Reset your password",
    body:
      "We received a request to reset the password for your Meeting Flow account. Use the secure link below to choose a new password.",
    label: "Reset password",
    url:
      "{{ .SiteURL }}/auth/confirm?token_hash={{ .TokenHash }}&type=recovery",
    note:
      "This link can only be used once. If you did not request a password reset, you can safely ignore this email.",
  },
  {
    kind: "email_change",
    subject: "Confirm your Meeting Flow email change",
    heading: "Confirm your email change",
    body:
      "We received a request to change the email address associated with your Meeting Flow account. Confirm the change using the secure link below.",
    label: "Confirm email change",
    url: "{{ .ConfirmationURL }}",
    note:
      "If you did not request this change, do not confirm it. Contact Meeting Flow support for assistance.",
  },
  {
    kind: "invite",
    subject: "You are invited to Meeting Flow",
    heading: "Your Meeting Flow invitation",
    body:
      "You have been invited to create a Meeting Flow account. Accept your invitation to get started.",
    label: "Accept invitation",
    url: "{{ .ConfirmationURL }}",
    note:
      "If you were not expecting this invitation, you can safely ignore this email.",
  },
  {
    kind: "magic_link",
    subject: "Your Meeting Flow sign-in link",
    heading: "Sign in to Meeting Flow",
    body: "Use the secure link below to sign in to your Meeting Flow account.",
    label: "Sign in securely",
    url: "{{ .ConfirmationURL }}",
    note:
      "This link can only be used once. If you did not request it, you can safely ignore this email.",
  },
  {
    kind: "reauthentication",
    subject: "Your Meeting Flow verification code",
    heading: "Verify your identity",
    body:
      "Enter the verification code below to confirm it is you and continue with your account request.",
    code: "{{ .Token }}",
    note:
      "Do not share this code with anyone. If you did not request it, you can safely ignore this email.",
  },
  {
    kind: "password_changed_notification",
    subject: "Your Meeting Flow password changed",
    heading: "Your password was changed",
    body: "The password for your Meeting Flow account was recently changed.",
    label: "Review your account",
    url: "{{ .SiteURL }}/dashboard/profile",
    note:
      "If you did not make this change, reset your password immediately and contact Meeting Flow support.",
  },
  {
    kind: "email_changed_notification",
    subject: "Your Meeting Flow email changed",
    heading: "Your email address was changed",
    body:
      "The email address associated with your Meeting Flow account was changed.",
    details: [{ label: "Previous email", value: "{{ .OldEmail }}" }, {
      label: "New email",
      value: "{{ .Email }}",
    }],
    label: "Review your account",
    url: "{{ .SiteURL }}/dashboard/profile",
    note:
      "If you did not make this change, contact Meeting Flow support immediately.",
  },
];
const config: Record<string, unknown> = {
  mailer_notifications_password_changed_enabled: true,
  mailer_notifications_email_changed_enabled: true,
};
for (const a of auth) {
  const html = renderEmailDocument({
    icon: a.kind === "recovery"
      ? "key"
      : ["confirmation", "email_change", "email_changed_notification", "invite"]
          .includes(a.kind)
      ? "mail"
      : "shield",
    title: a.subject,
    heading: a.heading,
    preheader: a.body,
    body: a.body,
    category: a.kind.endsWith("_notification")
      ? "Account security"
      : "Account verification",
    note: a.note,
    details: a.details,
    code: a.code,
    action: a.url ? { label: a.label!, url: a.url } : undefined,
  });
  await Deno.writeTextFile(`supabase/templates/${a.kind}.html`, html + "\n");
  config[`mailer_subjects_${a.kind}`] = a.subject;
  config[`mailer_templates_${a.kind}_content`] = html;
}
await Deno.writeTextFile(
  "supabase/templates/auth-email-config.json",
  JSON.stringify(config, null, 2) + "\n",
);
const previews = [
  {
    label: "Subscription renewal",
    html: renderLifecycleEmail("subscription_renewed", {
      plan: "pro",
      amount_cents: 1299,
      currency: "USD",
      period_end: "2026-11-09T00:00:00Z",
    }).html,
  },
  {
    label: "Payment action required",
    html: renderLifecycleEmail("payment_failed", {
      plan: "pro",
      amount_cents: 1299,
      currency: "USD",
    }).html,
  },
  {
    label: "Low credit balance",
    html: renderLifecycleEmail("credits_low", {
      remaining: 95,
      period_end: "2026-11-09T00:00:00Z",
    }).html,
  },
  {
    label: "Password recovery",
    html: String(config.mailer_templates_recovery_content).replace(
      "{{ .SiteURL }}",
      "https://www.meetingflowapp.com",
    ).replace("{{ .TokenHash }}", "preview-token"),
  },
  {
    label: "Email confirmation",
    html: String(config.mailer_templates_confirmation_content).replace(
      "{{ .ConfirmationURL }}",
      "https://www.meetingflowapp.com",
    ),
  },
  {
    label: "Verification code",
    html: String(config.mailer_templates_reauthentication_content).replace(
      "{{ .Token }}",
      "483 219",
    ),
  },
];
await Deno.mkdir("docs/design/email-templates", { recursive: true });
for (let i = 0; i < previews.length; i++) {
  await Deno.writeTextFile(
    `docs/design/email-templates/example-${i + 1}.html`,
    previews[i].html,
  );
}
const gallery =
  `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Meeting Flow email templates</title><style>body{margin:0;background:#111214;color:#f4f4f5;font-family:Arial,sans-serif}main{max-width:1400px;margin:auto;padding:40px 24px}h1{font-size:28px;margin:0 0 10px}p{color:#aeb0b9;margin:0 0 30px}.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(320px,1fr));gap:24px}h2{font-size:15px;margin:0 0 12px}iframe{border:1px solid #36373d;width:100%;height:800px;border-radius:8px;background:#1b1c20}@media(max-width:400px){main{padding:24px 12px}.grid{grid-template-columns:1fr}}</style></head><body><main><h1>Meeting Flow email templates</h1><p>Transactional billing, credit balance, and account security messages.</p><div class="grid">${
    previews.map((p, i) =>
      `<section><h2>${escapeHtml(p.label)}</h2><iframe title="${
        escapeHtml(p.label)
      }" src="example-${i + 1}.html"></iframe></section>`
    ).join("")
  }</div></main></body></html>`;
await Deno.writeTextFile("docs/design/email-templates/index.html", gallery);
console.log("Generated eight hosted Auth templates and six email previews.");
