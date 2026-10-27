import type { Metadata } from "next";
import { pageMetadata } from "@/lib/seo";
import { DocPage } from "@/components/site/doc-page";
import { LEGAL_ENTITY, LEGAL_UPDATED } from "@/lib/legal";

export const metadata: Metadata = pageMetadata({
  title: "Terms of Service",
  description:
    "Read Meeting Flow’s terms for accounts, subscriptions, credits and acceptable use. Understand meeting consent, cancellation and responsible AI assistance.",
  path: "/terms",
});

const TOC = [
  { id: "agreement", label: "This agreement" },
  { id: "accounts", label: "Accounts and eligibility" },
  { id: "plans", label: "Plans and credits" },
  { id: "fairuse", label: "Fair use and rate limits" },
  { id: "billing", label: "Billing" },
  { id: "cancel", label: "Cancellation and refunds" },
  { id: "use", label: "Acceptable use" },
  { id: "integrity", label: "Interviews, exams and honesty" },
  { id: "consent", label: "Recording consent" },
  { id: "ip", label: "Your content and ours" },
  { id: "ai", label: "AI output" },
  { id: "third-party", label: "Third-party services" },
  { id: "suspension", label: "Suspension and termination" },
  { id: "warranty", label: "No warranty" },
  { id: "liability", label: "Limitation of liability" },
  { id: "indemnity", label: "Indemnity" },
  { id: "law", label: "Governing law" },
  { id: "misc", label: "General" },
  { id: "changes", label: "Changes" },
];

export default function TermsPage() {
  return (
    <DocPage
      eyebrow="Legal"
      title="Terms of service"
      intro="The agreement between you and Meeting Flow. Plain language where possible; the obligations are real either way."
      updated={LEGAL_UPDATED}
      toc={TOC}
    >
      <h2 id="agreement">This agreement</h2>
      <p>
        These terms are a contract between you and {LEGAL_ENTITY.name}, operated
        from {LEGAL_ENTITY.jurisdiction} (&ldquo;we&rdquo;, &ldquo;us&rdquo;). By
        creating an account or using the desktop app, you accept them. If you are
        agreeing on behalf of an organisation, you confirm you have authority to
        bind it. Our <a href="/privacy">privacy policy</a> forms part of this
        agreement.
      </p>

      <h2 id="accounts">Accounts and eligibility</h2>
      <ul>
        <li>You must be at least 16 years old to use Meeting Flow.</li>
        <li>
          You must confirm your email address before AI features unlock. This is
          how we stop automated signups from consuming the free allowance.
        </li>
        <li>
          You are responsible for keeping your credentials secure and for
          activity under your account.
        </li>
        <li>
          <strong>Accounts are for one person.</strong> Do not share logins.
          Concurrent use from multiple people is a breach of these terms and we
          may suspend the account.
        </li>
        <li>Give us accurate information, and keep it current.</li>
      </ul>

      <h2 id="plans">Plans and credits</h2>
      <p>
        Each plan includes a monthly allowance of credits. A credit represents a
        fixed, buffered amount of the underlying provider cost, and different
        actions consume different amounts:
      </p>
      <ul>
        <li>
          <strong>Live transcription</strong> is charged per minute of each
          active audio lane while it is connected. It is the largest single cost
          in a typical meeting. Choosing an on-device engine in settings costs no
          credits at all.
        </li>
        <li>
          <strong>AI answers, screen analysis and reports</strong> are charged on
          measured model usage. We reserve an estimate before the request and
          reconcile it to the real figure afterwards, in whichever direction the
          difference falls.
        </li>
        <li>Allowances reset at the start of each billing period.</li>
        <li>
          <strong>Unused plan credits do not roll over.</strong> Credit Boost
          packs are available to paid plans only. Their credits expire 30 days
          after purchase and are consumed only after the monthly allowance is
          used up, soonest-expiring first. Pack credits bought before 26 October
          2026 do not expire.
        </li>
        <li>
          When an allowance is exhausted, AI features stop until the period
          resets, you buy a pack, or you move to a higher plan.
        </li>
        <li>
          Any estimate of meeting time shown next to a credit amount assumes the
          default Smart Saver setting — your microphone transcribed on your
          device, the other person&apos;s audio transcribed live in the cloud —
          and typical AI use, which comes to about 4.5 credits a minute.
          Transcribing both audio lanes in the cloud, or choosing a
          higher-priced live engine, can use up to about four times as many
          credits a minute. These are estimates; your actual usage will differ.
        </li>
        <li>
          Published limits may change. We will notify you before reducing the
          allowance on a plan you are currently paying for.
        </li>
      </ul>

      <h2 id="fairuse">Fair use and rate limits</h2>
      <p>
        Each plan carries a request rate limit, sized well above what a real
        meeting produces. It exists to contain runaway clients and automated
        abuse, not to ration normal use. Background features — predicted
        follow-ups, speculative answers — are paused before anything you are
        actively waiting on, so a limit should be invisible during a live
        conversation.
      </p>
      <p>
        We may adjust these limits to protect service availability. We may also
        apply stricter limits to an account that is generating load
        indistinguishable from automated abuse.
      </p>

      <h2 id="billing">Billing</h2>
      <p>
        Payments are processed by Stripe. Subscriptions renew automatically at
        the interval you selected until cancelled. Prices are shown before
        checkout; where local pricing applies, you are billed in that currency
        and the local allowance shown at checkout is what applies. Taxes may be
        added depending on your location.
      </p>
      <p>
        We may change prices. Changes take effect at your next renewal, and we
        will tell you before they do. Continuing after that is acceptance; if you
        would rather not, cancel before the renewal date.
      </p>

      <h2 id="cancel">Cancellation and refunds</h2>
      <p>
        Cancel any time from the Stripe customer portal. Access continues to the
        end of the period you have already paid for, and the subscription is not
        renewed. We do not automatically pro-rate refunds for partial periods,
        and credit packs are non-refundable once credits have been used.
      </p>
      <p>
        If something went wrong on our side — a failed session, a charge you did
        not authorise, credits consumed by a fault in our software — contact us.
        We would rather fix it than argue about it. Statutory refund rights in
        your country are unaffected by anything in this section.
      </p>
      <p>
        The windows, limits and exclusions that decide whether a charge is
        refunded are set out in full in our <a href="/refunds">Refund policy</a>,
        which forms part of these terms.
      </p>

      <h2 id="use">Acceptable use</h2>
      <p>You agree not to:</p>
      <ul>
        <li>Resell, sublicense, or expose the service as your own product.</li>
        <li>Reverse engineer the app, or circumvent plan limits, rate limits, or billing.</li>
        <li>
          Use the AI proxy as a general-purpose model API, or route traffic
          through it that is unrelated to meeting assistance.
        </li>
        <li>Use it to break the law, or to harass, defraud or impersonate anyone.</li>
        <li>Generate content that facilitates violence, hate, sexual exploitation, self-harm or other serious wrongdoing.</li>
        <li>Automate abusive request volumes, or share an account between people.</li>
        <li>Upload content you do not have the right to share with us and our processors.</li>
      </ul>
      <p>
        Requests are screened by automated safety systems, and content that
        breaches these rules may be blocked.
      </p>

      <h2 id="integrity">Interviews, exams and honesty</h2>
      <p>
        Meeting Flow assists you during live conversations, and we are not going
        to pretend that raises no questions.
      </p>
      <ul>
        <li>
          <strong>You are responsible for how you use it.</strong> Many employers,
          proctoring services, certification bodies and academic institutions
          prohibit real-time assistance. Using Meeting Flow where it is
          prohibited may cost you an offer, a qualification, or a job.
        </li>
        <li>
          <strong>Do not use it to cheat on a proctored exam or an academic
          assessment.</strong> That is a breach of these terms, and we will
          terminate accounts we find doing it.
        </li>
        <li>
          The suggestions are a prompt, not a script. What you choose to say is
          yours, and you are accountable for it.
        </li>
      </ul>

      <h2 id="consent">Recording consent</h2>
      <p>
        <strong>
          You are responsible for complying with the recording and consent laws
          that apply to you.
        </strong>{" "}
        Many jurisdictions require all parties to a conversation to be informed
        before it is captured or transcribed. Meeting Flow gives you the
        technical ability to transcribe a meeting; it does not give you legal
        permission to do so. Check the rules for your location and for the
        locations of the people you meet with.
      </p>

      <h2 id="ip">Your content and ours</h2>
      <p>
        Your résumé, job descriptions, notes and transcripts remain yours. You
        grant us only the licence needed to operate the service: to store that
        content and pass it to the providers that transcribe your audio and
        generate your answers. <strong>We do not use your content to train
        models</strong>, and we do not sell it.
      </p>
      <p>
        The software, brand and interface are ours and remain ours. Nothing here
        transfers any of it to you. Feedback you send us, we may act on freely.
      </p>

      <h2 id="ai">AI output</h2>
      <p>
        Model output is generated text. It can be confidently wrong, out of date,
        or inappropriate for your situation. Transcription can mishear. Read what
        the app suggests before you say it — you are accountable for what you
        tell an interviewer or a client, not us. Do not rely on it for legal,
        medical, financial or other professional advice.
      </p>

      <h2 id="third-party">Third-party services</h2>
      <p>
        Meeting Flow depends on third-party providers for transcription, model
        inference and payments. Their availability and behaviour are outside our
        control, and a provider outage may interrupt the service. Their handling
        of data is described in our <a href="/privacy">privacy policy</a>.
      </p>

      <h2 id="suspension">Suspension and termination</h2>
      <p>
        We may suspend or terminate an account that breaches these terms, is
        causing harm to the service or to other users, or is subject to unpaid
        charges. Where we can, we will tell you why and give you a chance to put
        it right first; where a breach is serious we may act immediately.
      </p>
      <p>
        You may close your account at any time from the dashboard. Doing so
        deletes your records and forfeits any unused credits.
      </p>

      <h2 id="warranty">No warranty</h2>
      <p>
        The service is provided &ldquo;as is&rdquo; and &ldquo;as
        available&rdquo;. To the maximum extent permitted by law we disclaim all
        implied warranties, including merchantability, fitness for a particular
        purpose and non-infringement. We do not warrant that transcription will
        be accurate, that suggestions will be correct or useful, that the app
        will remain undetectable by any third party, or that the service will be
        uninterrupted or error-free.
      </p>

      <h2 id="liability">Limitation of liability</h2>
      <p>
        To the maximum extent permitted by law, we are not liable for indirect,
        incidental, special or consequential damages, or for lost profits,
        opportunities, offers or data. Our aggregate liability for any claim is
        limited to the amount you paid us in the twelve months before the claim
        arose.
      </p>
      <p>
        Nothing here excludes liability that cannot lawfully be excluded,
        including for death or personal injury caused by negligence, or for
        fraud. Some jurisdictions do not allow certain exclusions, in which case
        the limits above apply only as far as that law permits.
      </p>

      <h2 id="indemnity">Indemnity</h2>
      <p>
        You agree to indemnify us against claims, losses and reasonable legal
        costs arising from your use of the service in breach of these terms — in
        particular claims relating to recording a conversation without the
        consent required where you are, or to using the service where a third
        party had prohibited it.
      </p>

      <h2 id="law">Governing law and disputes</h2>
      <p>
        This agreement is governed by {LEGAL_ENTITY.governingLaw}, without regard
        to conflict-of-laws rules. Disputes will be brought in{" "}
        {LEGAL_ENTITY.venue}. If you are a consumer, you keep the benefit of any
        mandatory protections and any right to bring proceedings in the courts of
        the country where you live.
      </p>
      <p>
        Before starting proceedings, please contact us at{" "}
        <a href={`mailto:${LEGAL_ENTITY.supportEmail}`}>{LEGAL_ENTITY.supportEmail}</a>.
        Most things are resolvable that way.
      </p>

      <h2 id="misc">General</h2>
      <ul>
        <li>
          <strong>Severability</strong> — if a provision is unenforceable, the
          rest stands.
        </li>
        <li>
          <strong>No waiver</strong> — not enforcing a right once does not waive
          it.
        </li>
        <li>
          <strong>Assignment</strong> — you may not assign this agreement without
          our consent. We may assign it as part of a merger, acquisition or sale
          of assets.
        </li>
        <li>
          <strong>Force majeure</strong> — neither party is liable for delays
          caused by events beyond reasonable control.
        </li>
        <li>
          <strong>Entire agreement</strong> — these terms and the privacy policy
          are the whole agreement between us about the service.
        </li>
      </ul>

      <h2 id="changes">Changes to these terms</h2>
      <p>
        We may update these terms. Material changes will be announced by email or
        in the app before they take effect, and the date at the top of this page
        will change. Continuing to use the service after that means you accept
        the revised terms. If you do not, cancel before they take effect.
      </p>
    </DocPage>
  );
}
