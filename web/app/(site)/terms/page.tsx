import type { Metadata } from "next";
import { DocPage } from "@/components/site/doc-page";

export const metadata: Metadata = {
  title: "Terms of service",
  description:
    "The terms covering your Meeting Flow account, subscription, acceptable use, and cancellation.",
  alternates: { canonical: "/terms" },
};

const TOC = [
  { id: "accounts", label: "Accounts" },
  { id: "plans", label: "Plans and credits" },
  { id: "billing", label: "Billing" },
  { id: "cancel", label: "Cancellation" },
  { id: "use", label: "Acceptable use" },
  { id: "consent", label: "Recording consent" },
  { id: "ip", label: "Your content" },
  { id: "warranty", label: "No warranty" },
  { id: "changes", label: "Changes" },
];

export default function TermsPage() {
  return (
    <DocPage
      eyebrow="Legal"
      title="Terms of service"
      intro="The agreement between you and Meeting Flow. Plain language where possible; the obligations are real either way."
      updated="10 August 2026"
      toc={TOC}
    >
      <h2 id="accounts">Accounts</h2>
      <p>
        You need an account to use the desktop app. You are responsible for
        keeping your credentials secure and for activity under your account.
        Accounts are for one person — do not share logins.
      </p>

      <h2 id="plans">Plans and credits</h2>
      <p>
        Each plan includes a monthly allowance of AI credits and transcription
        runtime. Credits are consumed per action: a fast streaming answer costs
        less than an advanced-model answer, and speech-to-text is charged per
        minute of audio.
      </p>
      <ul>
        <li>Allowances reset at the start of each billing period.</li>
        <li>Unused credits do not roll over.</li>
        <li>
          When an allowance is exhausted, AI features stop until the period
          resets or you move to a higher plan.
        </li>
        <li>
          Published limits may change. We will notify you before reducing the
          allowance on a plan you are currently paying for.
        </li>
      </ul>

      <h2 id="billing">Billing</h2>
      <p>
        Payments are processed by Stripe. Subscriptions renew automatically at
        the interval you selected until cancelled. Prices are shown before
        checkout; where local pricing applies, you are billed in that currency.
        Taxes may be added at checkout depending on your location.
      </p>

      <h2 id="cancel">Cancellation and refunds</h2>
      <p>
        Cancel any time from the Stripe customer portal. Access continues to the
        end of the period you have already paid for, and the subscription is not
        renewed. We do not automatically pro-rate refunds for partial periods,
        but if something went wrong on our side, contact us — we would rather fix
        it than argue about it.
      </p>

      <h2 id="use">Acceptable use</h2>
      <p>You agree not to:</p>
      <ul>
        <li>Resell, sublicense, or expose the service as your own product.</li>
        <li>Reverse engineer the app or circumvent plan limits.</li>
        <li>Use it to break the law, or to harass, defraud or impersonate anyone.</li>
        <li>Automate abusive request volumes against the API.</li>
      </ul>
      <p>
        We may suspend an account that is causing harm to the service or to other
        users, and will tell you why.
      </p>

      <h2 id="consent">Recording consent</h2>
      <p>
        <strong>
          You are responsible for complying with the recording and consent laws
          that apply to you.
        </strong>{" "}
        Many jurisdictions require all parties to a conversation to be informed
        before it is captured or transcribed. Meeting Flow gives you the
        technical ability to transcribe a meeting; it does not give you legal
        permission to do so. Check the rules for your location and the locations
        of the people you meet with.
      </p>

      <h2 id="ip">Your content</h2>
      <p>
        Your resume, job descriptions and notes remain yours. You grant us only
        the licence needed to operate the service: to store that content and pass
        it to the model that generates your answers. We do not use your content
        to train models.
      </p>
      <p>
        Model output is generated text. It can be wrong. Read it before you say
        it — you are accountable for what you tell an interviewer or a client.
      </p>

      <h2 id="warranty">No warranty; limitation of liability</h2>
      <p>
        The service is provided &ldquo;as is&rdquo;. We do not warrant that
        transcription will be accurate, that suggestions will be correct, or that
        the service will be uninterrupted. To the maximum extent permitted by
        law, our aggregate liability is limited to the amount you paid us in the
        twelve months before the claim.
      </p>

      <h2 id="changes">Changes to these terms</h2>
      <p>
        We may update these terms. Material changes will be announced by email or
        in the app before they take effect. Continuing to use the service after
        that means you accept the revised terms.
      </p>
    </DocPage>
  );
}
