import type { Metadata } from "next";
import { pageMetadata } from "@/lib/seo";
import { DocPage } from "@/components/site/doc-page";
import { LEGAL_ENTITY, LEGAL_UPDATED } from "@/lib/legal";

export const metadata: Metadata = pageMetadata({
  title: "Refund & Cancellation Policy",
  description:
    "Review Meeting Flow’s refund and cancellation policy for subscriptions and credit packs. Learn how to cancel your plan and request help with a refund.",
  path: "/refunds",
});

const TOC = [
  { id: "summary", label: "Summary" },
  { id: "cancel", label: "Cancelling" },
  { id: "subscriptions", label: "Subscription refunds" },
  { id: "packs", label: "Credit packs" },
  { id: "faults", label: "When we got it wrong" },
  { id: "chargebacks", label: "Disputes" },
  { id: "how", label: "How to request one" },
  { id: "statutory", label: "Your statutory rights" },
];

/**
 * A published refund policy is a payment-processor requirement, not a nicety —
 * Stripe expects one, and local Bangladeshi providers ask for a reachable URL
 * during onboarding. It is separate from the Terms because that is where people
 * (and reviewers) look for it.
 */
export default function RefundsPage() {
  return (
    <DocPage
      eyebrow="Legal"
      title="Refund and cancellation policy"
      intro="What happens when you cancel, when we give money back, and what becomes of credits you have already paid for. No fine print games."
      updated={LEGAL_UPDATED}
      toc={TOC}
    >
      <h2 id="summary">Summary</h2>
      <ul>
        <li>Cancel any time, in two clicks, from the billing portal.</li>
        <li>Cancelling keeps your access until the end of the period you already paid for.</li>
        <li>We do not automatically refund partial months.</li>
        <li>
          If the service failed you — an outage, a bug that burned credits, a
          charge you did not authorise — we refund it. Ask.
        </li>
        <li>Unused credit packs are refundable; used ones are not.</li>
      </ul>

      <h2 id="cancel">Cancelling</h2>
      <p>
        Open <strong>Dashboard → Billing</strong> and use the Stripe customer
        portal. Cancellation takes effect at the end of your current billing
        period: nothing renews after that, and you keep full access until then.
        There is no cancellation fee and no phone call.
      </p>
      <p>
        Deleting your account from <strong>Dashboard → Account</strong> also ends
        the subscription, but it is immediate and irreversible, and it forfeits
        any remaining credits. Cancel rather than delete if you may come back.
      </p>

      <h2 id="subscriptions">Subscription refunds</h2>
      <p>
        Subscriptions are billed in advance for the period you selected. We do
        not automatically pro-rate a refund when you cancel mid-period, because
        you keep the access you paid for until it ends.
      </p>
      <p>We will refund a subscription payment where:</p>
      <ul>
        <li>
          <strong>You were charged after cancelling.</strong> Always refunded in
          full.
        </li>
        <li>
          <strong>A renewal caught you by surprise and you have not used the
          period.</strong> If you contact us within 7 days of the charge and have
          consumed only a negligible number of credits, we refund it.
        </li>
        <li>
          <strong>The service was materially unavailable</strong> for a
          significant part of the period.
        </li>
        <li>
          <strong>Duplicate or unauthorised charges.</strong> Always refunded.
        </li>
      </ul>
      <p>
        We generally do not refund a period you have used substantially, or a
        plan bought by mistake once the credits are gone. If your situation sits
        somewhere in between, write to us and explain it — we would rather be
        fair than technically correct.
      </p>

      <h2 id="packs">Credit packs</h2>
      <ul>
        <li>Credit Boost packs are available to paid plans only.</li>
        <li>Pack credits expire 30 days after purchase, and are consumed only after your monthly allowance runs out. Credits that expire unused are not refunded. Pack credits bought before 26 October 2026 do not expire.</li>
        <li>
          An <strong>entirely unused pack</strong> can be refunded within 14 days
          of purchase.
        </li>
        <li>
          Once credits from a pack have been spent, the pack is non-refundable —
          the underlying provider cost has already been incurred on your behalf.
        </li>
        <li>Packs are not refunded on account deletion or cancellation.</li>
      </ul>

      <h2 id="faults">When we got it wrong</h2>
      <p>
        If our software consumed credits it should not have — a retry loop, a
        failed session that still billed, a charge for a response you never
        received — that is on us. We restore the credits, or refund the payment
        if credits are not the right remedy. You do not need to argue the point;
        tell us roughly when it happened and we will look at the usage log.
      </p>
      <p>
        Note that we do not refund credits spent on answers you did not find
        useful. The model can be wrong, the transcription can mishear, and the
        provider charged us either way. That risk is disclosed in the{" "}
        <a href="/terms">Terms</a> and is part of what the free tier exists to
        let you evaluate first.
      </p>

      <h2 id="chargebacks">Disputes and chargebacks</h2>
      <p>
        Please contact us before opening a chargeback. A chargeback freezes the
        account while the bank investigates, which usually takes far longer than
        a refund would have. If a chargeback is raised for a charge we have
        already refunded, or in bad faith, we may close the account.
      </p>

      <h2 id="how">How to request a refund</h2>
      <p>
        Email{" "}
        <a href={`mailto:${LEGAL_ENTITY.supportEmail}`}>{LEGAL_ENTITY.supportEmail}</a>{" "}
        with the email address on the account, the approximate date and amount of
        the charge, and one line on what went wrong. We reply on working days,
        usually within one.
      </p>
      <p>
        Approved refunds are returned to the original payment method. Stripe
        typically takes 5–10 business days to settle; local payment providers may
        differ, and we will tell you which applies.
      </p>

      <h2 id="statutory">Your statutory rights</h2>
      <p>
        Nothing in this policy limits rights you have under the consumer law
        where you live, including any statutory cooling-off period. Where local
        law gives you a stronger remedy than this page describes, that law wins.
      </p>
      <p>
        This policy is governed by {LEGAL_ENTITY.governingLaw} and forms part of
        our <a href="/terms">Terms of service</a>.
      </p>
    </DocPage>
  );
}
