import type { Metadata } from "next";
import { pageMetadata } from "@/lib/seo";
import Link from "next/link";
import {
  ArrowUpRight,
  BookOpen,
  CreditCard,
  FileLock2,
  LifeBuoy,
  Mail,
  ShieldAlert,
} from "lucide-react";
import { Card, Panel, SectionHeader } from "@/components/ui/primitives";
import { appConfig } from "@/lib/config";
import { HELP_TOPICS } from "@/lib/help";

export const metadata: Metadata = pageMetadata({
  title: "Contact Support: Account, Billing & Setup",
  description:
    "Contact Meeting Flow support for setup, account access, subscriptions, refunds or privacy questions. Find the right support channel and troubleshooting guide.",
  path: "/contact",
});

/**
 * Each route says who it is for and how fast it moves, so nobody queues behind
 * the wrong one or wonders whether their message vanished. A stated response
 * time is the single thing that stops "did you get this?" follow-ups.
 */
const routes = [
  {
    icon: LifeBuoy,
    title: "Something is broken",
    body: "Most problems — permissions, a stalled transcript, credits vanishing faster than expected — have a fix you can apply right now. Check the help center first; it is quicker than we are.",
    action: { label: "Help center", href: "/help" },
    subject: "Support",
    sla: "One working day",
  },
  {
    icon: CreditCard,
    title: "Billing and refunds",
    body: "Invoices, receipts, card changes and cancellation are self-service in the Stripe portal. Write to us for a refund, a charge you do not recognise, or credits consumed by a fault on our side.",
    action: { label: "Refund policy", href: "/refunds" },
    subject: "Billing",
    sla: "One working day",
  },
  {
    icon: ShieldAlert,
    title: "Security report",
    body: "Report vulnerabilities privately first, and give us a reasonable window to fix before disclosing. We will not pursue good-faith research.",
    action: { label: "Security overview", href: "/security" },
    subject: "Security",
    sla: "Acknowledged within two business days",
  },
  {
    icon: FileLock2,
    title: "Privacy and your data",
    body: "Access, export, correction or deletion requests, and questions about where your meeting audio goes. Deletion is also self-service from Dashboard → Account.",
    action: { label: "Privacy policy", href: "/privacy" },
    subject: "Privacy",
    sla: "Within 30 days, usually far sooner",
  },
  {
    icon: BookOpen,
    title: "Everything else",
    body: "Feature requests, partnerships, press, or a question none of the pages here answered.",
    subject: "Hello",
    sla: "We read all of it",
  },
];

export default function ContactPage() {
  const email = appConfig.supportEmail;

  function mailto(subject: string) {
    return email
      ? `mailto:${email}?subject=${encodeURIComponent(`[${subject}] `)}`
      : null;
  }

  return (
    <>
      <header className="relative isolate overflow-hidden px-6 pt-32 pb-14 md:px-10">
        <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
          <div className="absolute -top-56 left-1/2 h-[420px] w-[820px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(var(--brand-rgb)/0.12),transparent_68%)]" />
          <div className="absolute inset-0 bg-lattice opacity-60" />
        </div>
        <div className="mx-auto max-w-content">
          <div className="max-w-3xl">
            <p className="mf-eyebrow">Support</p>
            <h1 className="mt-4 font-display text-[clamp(2rem,5vw,3rem)] leading-[1.08] font-extrabold tracking-tight text-ink">
              Talk to a person
            </h1>
            <p className="mt-5 text-[15px] leading-relaxed text-ink-secondary">
              Small team, real replies, no ticket robot. Pick the closest route so
              your message lands with whoever can actually fix it — and if it is
              one of the common problems, the{" "}
              <Link href="/help" className="text-brand-300 underline-offset-4 hover:underline">
                help center
              </Link>{" "}
              will unblock you before we can.
            </p>
          </div>
        </div>
      </header>

      <div className="mx-auto max-w-content px-6 pb-24 md:px-10">
        <div className="grid gap-4 md:grid-cols-3">
          {routes.map(({ icon: Icon, title, body, action, subject, sla }) => {
            const href = mailto(subject);
            return (
              <Card key={title} className="flex flex-col p-6">
                <span className="flex size-10 items-center justify-center rounded-xl border border-hairline-subtle bg-white/[0.03] text-ink-secondary">
                  <Icon className="size-4" />
                </span>
                <h2 className="mt-4 font-display text-[15px] font-bold text-ink">
                  {title}
                </h2>
                <p className="mt-2 flex-1 text-[13px] leading-relaxed text-ink-tertiary">
                  {body}
                </p>
                <p className="mt-3 font-mono text-[10.5px] uppercase tracking-[0.1em] text-ink-faint">
                  {sla}
                </p>
                <div className="mt-5 flex flex-wrap items-center gap-3">
                  {href ? (
                    <a
                      href={href}
                      className="inline-flex h-9 items-center gap-2 rounded-full border border-white/10 bg-gradient-to-b from-white/[0.08] to-white/[0.02] px-4 text-[13px] font-semibold text-ink shadow-btn-3d-dark transition-all duration-200 hover:border-white/15 hover:from-white/[0.12] hover:to-white/[0.04] hover:shadow-btn-3d-dark-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-dark-active"
                    >
                      <Mail className="size-3.5" />
                      Email us
                    </a>
                  ) : null}
                  {action ? (
                    <Link
                      href={action.href}
                      className="inline-flex items-center gap-1.5 text-[13px] font-semibold text-brand-300 transition-colors hover:text-brand-200"
                    >
                      {action.label}
                      <ArrowUpRight className="size-3.5" />
                    </Link>
                  ) : null}
                </div>
              </Card>
            );
          })}
        </div>

        {email ? (
          <Panel className="mt-6 flex flex-col items-center gap-2 p-8 text-center">
            <p className="mf-eyebrow">Direct</p>
            <a
              href={`mailto:${email}`}
              className="font-display text-xl font-bold text-brand-300 underline-offset-4 hover:underline"
            >
              {email}
            </a>
            <p className="text-[13px] text-ink-tertiary">
              We answer on working days, usually within one.
            </p>
          </Panel>
        ) : (
          // Better an honest gap than a form that quietly discards messages.
          <Panel className="mt-6 p-8 text-center">
            <p className="mf-eyebrow">Direct</p>
            <p className="mt-3 text-[13px] leading-relaxed text-ink-tertiary">
              No support address is configured for this deployment. Set{" "}
              <code className="rounded bg-white/[0.06] px-1.5 py-0.5 font-mono text-[12px] text-ink">
                NEXT_PUBLIC_SUPPORT_EMAIL
              </code>{" "}
              to publish one here.
            </p>
          </Panel>
        )}

        <section className="mt-16">
          <SectionHeader
            eyebrow="Before you write"
            title="The things people write in about"
          />
          <p className="mt-4 max-w-2xl text-[14px] leading-relaxed text-ink-secondary">
            Each of these has a fix on the{" "}
            <Link href="/help" className="text-brand-300 underline-offset-4 hover:underline">
              help center
            </Link>
            . If yours is on this list, you will be unblocked faster there than
            by waiting for a reply.
          </p>
          <dl className="mt-8 divide-y divide-white/[0.05] border-y border-hairline-subtle">
            {HELP_TOPICS.flatMap((topic) =>
              topic.items.map((item) => (
                <div
                  key={item.symptom}
                  className="grid gap-2 py-5 md:grid-cols-[minmax(0,320px)_1fr] md:gap-8"
                >
                  <dt className="font-display text-[15px] font-semibold text-ink">
                    {item.symptom}
                  </dt>
                  <dd className="text-[14px] leading-relaxed text-ink-secondary">
                    {item.cause}{" "}
                    <Link
                      href={`/help/${item.slug}`}
                      className="text-brand-300 underline-offset-4 hover:underline"
                    >
                      How to fix it
                    </Link>
                  </dd>
                </div>
              )),
            )}
          </dl>
        </section>
      </div>
    </>
  );
}
