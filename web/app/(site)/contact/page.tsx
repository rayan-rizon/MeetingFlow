import type { Metadata } from "next";
import Link from "next/link";
import {
  ArrowUpRight,
  BookOpen,
  CreditCard,
  LifeBuoy,
  Mail,
  ShieldAlert,
} from "lucide-react";
import { Card, Panel, SectionHeader } from "@/components/ui/primitives";
import { appConfig } from "@/lib/config";
import { PRICING_FAQ } from "@/lib/plans";

export const metadata: Metadata = {
  title: "Contact",
  description:
    "Get help with your Meeting Flow account, billing, or a security report.",
  alternates: { canonical: "/contact" },
};

/** Each route says who it is for, so people do not queue behind the wrong one. */
const routes = [
  {
    icon: CreditCard,
    title: "Billing and subscriptions",
    body: "Invoices, receipts, card changes and cancellations are self-service in the Stripe customer portal — it is faster than waiting on us.",
    action: { label: "Open billing", href: "/dashboard/billing" },
    subject: "Billing",
  },
  {
    icon: LifeBuoy,
    title: "Something is broken",
    body: "Tell us your operating system, the app version, and what you were doing when it happened. Screenshots help.",
    subject: "Support",
  },
  {
    icon: ShieldAlert,
    title: "Security report",
    body: "Report vulnerabilities privately first. We acknowledge within two business days.",
    action: { label: "Security overview", href: "/security" },
    subject: "Security",
  },
  {
    icon: BookOpen,
    title: "Everything else",
    body: "Feature requests, partnerships, press, or a question the pages here did not answer.",
    subject: "Hello",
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
          <div className="absolute -top-56 left-1/2 h-[420px] w-[820px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(246_165_13/0.12),transparent_68%)]" />
          <div className="absolute inset-0 bg-lattice opacity-60" />
        </div>
        <div className="mx-auto max-w-3xl">
          <p className="mf-eyebrow">Support</p>
          <h1 className="mt-4 font-display text-[clamp(2rem,5vw,3rem)] leading-[1.08] font-extrabold tracking-tight text-ink">
            Talk to a person
          </h1>
          <p className="mt-5 text-[15px] leading-relaxed text-ink-secondary">
            Small team, real replies. Pick the closest route below so your
            message lands with whoever can actually fix it.
          </p>
        </div>
      </header>

      <div className="mx-auto max-w-content px-6 pb-24 md:px-10">
        <div className="grid gap-4 md:grid-cols-2">
          {routes.map(({ icon: Icon, title, body, action, subject }) => {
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
                <div className="mt-5 flex flex-wrap items-center gap-3">
                  {href ? (
                    <a
                      href={href}
                      className="inline-flex h-9 items-center gap-2 rounded-lg border border-hairline bg-white/[0.04] px-4 text-[13px] font-semibold text-ink transition-colors hover:bg-white/[0.08]"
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
            title="Answers to the usual questions"
          />
          <dl className="mt-8 divide-y divide-white/[0.05] border-y border-hairline-subtle">
            {PRICING_FAQ.map((item) => (
              <div key={item.q} className="grid gap-2 py-5 md:grid-cols-[minmax(0,320px)_1fr] md:gap-8">
                <dt className="font-display text-[15px] font-semibold text-ink">
                  {item.q}
                </dt>
                <dd className="text-[14px] leading-relaxed text-ink-secondary">
                  {item.a}
                </dd>
              </div>
            ))}
          </dl>
        </section>
      </div>
    </>
  );
}
