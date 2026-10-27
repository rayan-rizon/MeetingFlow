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
  { id: "terms", label: "Words we use" },
  { id: "cancel", label: "Cancelling" },
  { id: "subscriptions", label: "Subscription refunds" },
  { id: "packs", label: "Credit packs" },
  { id: "ai-usage", label: "AI usage is not refundable" },
  { id: "faults", label: "When we got it wrong" },
  { id: "declined", label: "Refunds we decline" },
  { id: "after", label: "What a refund changes" },
  { id: "chargebacks", label: "Disputes" },
  { id: "how", label: "How to request one" },
  { id: "changes", label: "Changes to this policy" },
  { id: "statutory", label: "Your statutory rights" },
];

/**
 * A published refund policy is a payment-processor requirement, not a nicety —
 * Stripe expects one, and local Bangladeshi providers ask for a reachable URL
 * during onboarding. It is separate from the Terms because that is where people
 * (and reviewers) look for it.
 *
 * Every window and threshold is a number on purpose. "Negligible" or
 * "substantial" invites an argument; 48 hours and 5% do not.
 */
export default function RefundsPage() {
  return (
    <DocPage
      eyebrow="Legal"
      title="Refund and cancellation policy"
      intro="What happens when you cancel, when we give money back, and what becomes of credits you have already paid for. Every limit below is a number, so you know where you stand before you buy."
      updated={LEGAL_UPDATED}
      toc={TOC}
    >
      <h2 id="summary">Summary</h2>
      <ul>
        <li>Cancel any time, in two clicks, from the billing portal. Access continues to the end of the period you paid for.</li>
        <li>
          A <strong>new subscription</strong> can be refunded within{" "}
          <strong>48 hours</strong> if you have used no more than{" "}
          <strong>5%</strong> of its credits. Once per customer.
        </li>
        <li>
          A <strong>renewal</strong> can be refunded within <strong>7 days</strong>{" "}
          if you have used no more than <strong>5%</strong> of its credits. Once
          per customer in any 12 months.
        </li>
        <li>Payments made with a promo code are final, except where we were at fault.</li>
        <li>
          Credits spent on AI answers, transcription and screen analysis are not
          refundable, whether or not the result was useful.
        </li>
        <li>
          An <strong>entirely unused</strong> credit pack can be refunded within{" "}
          <strong>14 days</strong>.
        </li>
        <li>
          If our service failed you — an outage, a bug that burned credits, a
          charge you did not authorise — we put it right. Tell us within{" "}
          <strong>30 days</strong>.
        </li>
        <li>We never charge a fee for processing a refund.</li>
      </ul>

      <h2 id="terms">Words we use</h2>
      <p>These terms mean the same thing everywhere on this page.</p>
      <ul>
        <li>
          <strong>Charge</strong> — one payment, as shown on a single Stripe
          receipt or invoice.
        </li>
        <li>
          <strong>Billing period</strong> — the month or year a subscription
          charge pays for. Annual plans receive their credit allowance one month
          at a time; for an annual plan, “the period’s allowance” below means the
          first month’s allowance.
        </li>
        <li>
          <strong>Credits used</strong> — every credit deducted from your monthly
          allowance, a credit pack or a meeting overdraft, by any device signed in
          to your account. This includes sessions left running, captures you
          triggered, and answers you did not find useful. Our usage log is the
          record of what was used and when.
        </li>
        <li>
          <strong>Customer</strong> — the person behind an account. Accounts that
          share a payment method, a device, or an underlying email address are
          treated as one customer.
        </li>
        <li>
          <strong>Our fault</strong> — a defect in our software or an outage of
          our service, including an upstream AI or transcription provider we rely
          on, that we can confirm in our logs. It does not include your device,
          microphone, audio routing, network, operating-system permissions, the
          meeting platform you use, or settings you chose.
        </li>
        <li>
          <strong>Request</strong> — an email to our support address from the
          email on the account. A request is on time if it reaches us before the
          window closes.
        </li>
      </ul>

      <h2 id="cancel">Cancelling</h2>
      <p>
        Open <strong>Dashboard → Billing</strong> and cancel renewal, or use the
        Stripe customer portal. Cancellation takes effect at the end of your
        current billing period: nothing renews after that, and you keep full
        access until then. There is no cancellation fee and no phone call.
      </p>
      <p>
        Cancelling is your responsibility. Not using the app, uninstalling it, or
        emailing us does not cancel a subscription unless we reply to confirm we
        have cancelled it. The billing portal is instant; email can take a
        working day, so write at least 3 working days before your renewal date
        if you rely on it.
      </p>
      <p>
        Deleting your account from <strong>Dashboard → Account</strong> also ends
        the subscription, but it is immediate and irreversible, and it forfeits
        any remaining credits without a refund. Cancel rather than delete if you
        may come back.
      </p>

      <h2 id="subscriptions">Subscription refunds</h2>
      <p>
        Subscriptions are billed in advance. Monthly credit allowances do not roll
        over, and we do not pro-rate a refund when you cancel mid-period, because
        you keep the access you paid for until it ends. The Free plan exists so
        you can test Meeting Flow in a real meeting before you pay.
      </p>

      <h3>New subscriptions</h3>
      <p>
        The first charge of a paid plan is refunded in full if you request it
        within <strong>48 hours</strong> of the charge and have used no more than{" "}
        <strong>5% of that period’s credit allowance</strong>. Each customer can
        use this once, on any plan, ever. It does not apply to a charge paid with
        a promo code.
      </p>

      <h3>Renewals</h3>
      <p>
        A renewal you did not mean to keep is refunded in full if you request it
        within <strong>7 days</strong> of the renewal charge and have used no more
        than <strong>5% of that period’s credit allowance</strong> since it
        renewed. Each customer can use this once in any 12 months. After 7 days,
        or past 5%, a renewal is final — including when you forgot to cancel or
        did not open the app.
      </p>

      <h3>Upgrades and downgrades</h3>
      <p>
        An upgrade takes effect immediately and is billed pro rata. Once credits
        from the higher allowance have been used, the upgrade charge is final. A
        downgrade or a switch from annual to monthly billing starts when your
        current period ends, and we do not refund the difference for the time
        before it.
      </p>

      <h3>Annual plans</h3>
      <p>
        Annual plans follow the same 48-hour and 7-day windows. After those
        windows, the remaining months of an annual term are not refunded;
        cancelling stops the next annual renewal and you keep access until the
        term ends.
      </p>

      <h3>When the service is unavailable</h3>
      <p>
        If a fault on our side makes the service unusable for more than{" "}
        <strong>24 hours in a row</strong>, or for more than{" "}
        <strong>10% of a billing period</strong> in total, we compensate the
        affected time — by restoring credits or extending your period, or by a
        pro-rata refund where those would not help you. Short interruptions and
        degraded speed are not covered.
      </p>

      <h2 id="packs">Credit packs</h2>
      <ul>
        <li>Credit Boost packs are available to paid plans only.</li>
        <li>Pack credits expire 30 days after purchase, and are consumed only after your monthly allowance runs out. Credits that expire unused are not refunded. Pack credits bought before 26 October 2026 do not expire.</li>
        <li>
          An <strong>entirely unused pack</strong> can be refunded within 14 days
          of purchase. A pack counts as used the moment any of its credits are
          drawn — including credits that repay a meeting overdraft, which a new
          pack does first.
        </li>
        <li>
          Once credits from a pack have been spent, the pack is non-refundable —
          the underlying provider cost has already been incurred on your behalf.
        </li>
        <li>Packs are not refunded on account deletion or cancellation.</li>
      </ul>

      <h2 id="ai-usage">AI usage is not refundable</h2>
      <p>
        Every credit pays for real work done the moment you use it: audio sent to
        a transcription provider, a question sent to an AI model, a screenshot
        analysed. We pay those providers immediately and cannot recover that
        cost, so we do not refund credits spent on:
      </p>
      <ul>
        <li>Answers that were wrong, incomplete, too slow for your purpose, or not what you hoped for.</li>
        <li>Transcription that misheard a word, an accent or a language.</li>
        <li>Sessions you left running, or meetings you forgot to stop.</li>
        <li>Usage by anyone you let use your account or device.</li>
        <li>Problems caused by your microphone, audio setup, network, device or permissions.</li>
        <li>A meeting, interview or call that did not go the way you wanted.</li>
        <li>Features that work as described but did not suit you.</li>
      </ul>
      <p>
        AI can be wrong; that risk is disclosed in the <a href="/terms">Terms</a>.
        Use the Free plan to judge the quality before paying.
      </p>

      <h2 id="faults">When we got it wrong</h2>
      <p>
        If our software consumed credits it should not have — a retry loop, a
        failed session that still billed, a charge for a response you never
        received — that is on us. We restore the credits, or refund the payment
        if credits are not the right remedy. Tell us roughly when it happened and
        we will check the usage log; screenshots and the device you used help.
      </p>
      <ul>
        <li>Report it within <strong>30 days</strong> of the affected usage or charge.</li>
        <li>A duplicate charge, or a charge after you cancelled, is always refunded in full.</li>
        <li>Fault refunds do not count toward your once-per-customer limits, and you keep your access.</li>
      </ul>

      <h2 id="declined">Refunds we decline</h2>
      <p>
        We refuse a refund, or reverse a credit restoration, where the request
        shows signs of abuse, including:
      </p>
      <ul>
        <li>Opening several accounts to repeat a refund or the Free plan.</li>
        <li>Buying, refunding and buying again — by the same person, payment method or device.</li>
        <li>Using a plan for the meeting or interview you bought it for, then asking for the money back.</li>
        <li>Sharing, reselling or lending an account.</li>
        <li>Usage that breaks the <a href="/terms">Terms</a> or acceptable-use rules.</li>
        <li>A purchase we reasonably believe was made with a stolen or unauthorised payment method; the cardholder should contact their bank.</li>
      </ul>

      <h2 id="after">What a refund changes</h2>
      <ul>
        <li>
          A full refund of a subscription charge cancels that subscription
          immediately and removes the remaining allowance for that period.
        </li>
        <li>A refunded pack’s credits are removed from your balance.</li>
        <li>
          A partial refund, a goodwill refund or restored credits do not cancel
          a subscription. It keeps renewing until you cancel it yourself.
        </li>
        <li>
          Refunds go back to the original payment method only, in the currency
          you were charged. If your bank converts it at a different rate, that
          difference is between you and your bank. Stripe typically takes 5–10
          business days to settle.
        </li>
        <li>We never deduct a processing fee from a refund.</li>
      </ul>

      <h2 id="chargebacks">Disputes and chargebacks</h2>
      <p>
        Please contact us before opening a chargeback — we answer faster than a
        bank does. While a chargeback is open, paid features on the account are
        paused, and we share the usage record for the charge with the payment
        processor.
      </p>
      <p>
        If a chargeback is raised for a charge we have already refunded, for a
        renewal you authorised and did not cancel in time, or otherwise in bad
        faith, we may close the account and decline future purchases.
      </p>

      <h2 id="how">How to request a refund</h2>
      <p>
        Email{" "}
        <a href={`mailto:${LEGAL_ENTITY.supportEmail}`}>{LEGAL_ENTITY.supportEmail}</a>{" "}
        from the email address on the account, with:
      </p>
      <ul>
        <li>The receipt or invoice number from Stripe, or the date and amount of the charge.</li>
        <li>Which plan or pack it was.</li>
        <li>One or two lines on what happened.</li>
      </ul>
      <p>
        We reply on working days, usually within one. Requests from a different
        email address may need extra checks before we can act on them.
      </p>

      <h2 id="changes">Changes to this policy</h2>
      <p>
        We may update this policy. The version that applies to a charge is the
        one published on the date of that charge, so each renewal follows the
        version live on its renewal date. The “last updated” date at the top
        changes whenever we do.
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
