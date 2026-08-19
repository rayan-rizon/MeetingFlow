import type { Metadata } from "next";
import { DocPage } from "@/components/site/doc-page";

export const metadata: Metadata = {
  title: "Privacy",
  description:
    "What Meeting Flow collects, what stays on your device, who processes it, and how to delete your data.",
  alternates: { canonical: "/privacy" },
};

const TOC = [
  { id: "summary", label: "Summary" },
  { id: "collect", label: "What we collect" },
  { id: "audio", label: "Audio and transcripts" },
  { id: "processors", label: "Processors" },
  { id: "retention", label: "Retention" },
  { id: "rights", label: "Your rights" },
  { id: "cookies", label: "Cookies" },
  { id: "contact", label: "Contact" },
];

export default function PrivacyPage() {
  return (
    <DocPage
      eyebrow="Legal"
      title="Privacy policy"
      intro="Meeting Flow listens to meetings, so the honest version of this page matters more than the legal boilerplate. Here is exactly what is collected, what never leaves your machine, and who else touches it."
      updated="10 August 2026"
      toc={TOC}
    >
      <h2 id="summary">Summary</h2>
      <p>
        Transcription runs locally on your computer. Meeting audio is not
        uploaded, stored, or recorded by us unless you deliberately switch to a
        cloud transcription model. What we hold on our servers is your account,
        your subscription state, the context you type into your profile, and
        counters describing how much you have used.
      </p>

      <h2 id="collect">What we collect</h2>
      <h3>Account data</h3>
      <ul>
        <li>Email address and display name, used to sign you in and contact you about your account.</li>
        <li>Country and currency preference, used to show and charge the right price.</li>
        <li>A Stripe customer identifier. Card details are held by Stripe, never by us.</li>
      </ul>

      <h3>Context you provide</h3>
      <ul>
        <li>
          The role, company, job description, resume text and extra notes you
          enter on your context profile. This is the material the assistant
          reasons from, and you can clear it at any time.
        </li>
      </ul>

      <h3>Usage data</h3>
      <ul>
        <li>
          Per-request records: request type, which model answered, token counts,
          audio duration and credit cost. These enforce your plan limits and
          power the usage charts in your dashboard.
        </li>
        <li>
          Session records: meeting type, duration, and how many questions were
          answered. <strong>Transcript content is not included.</strong>
        </li>
      </ul>

      <h2 id="audio">Audio and transcripts</h2>
      <p>
        By default the desktop app runs a speech-to-text model on your own hardware.
        Audio frames are processed in memory and discarded; nothing is written to
        disk or sent over the network.
      </p>
      <p>
        To generate an answer, the app sends the relevant transcript text plus
        your context profile to the answer model. It does not send audio. If you
        explicitly select a cloud transcription model in settings, audio is sent
        to that provider for that session — the app tells you when this is active.
      </p>

      <h2 id="processors">Processors</h2>
      <ul>
        <li>
          <strong>Supabase</strong> — database, authentication and edge functions.
          Hosts your account, subscription and usage records.
        </li>
        <li>
          <strong>Stripe</strong> — payments, invoices and the customer portal.
          Receives your email and billing details directly.
        </li>
        <li>
          <strong>Model providers</strong> — receive transcript text and context
          to generate an answer. They do not receive your email, name or billing
          information.
        </li>
        <li>
          <strong>Sentry</strong> — error reports from the site and app. Contains
          stack traces and a user id, not transcript content.
        </li>
      </ul>

      <h2 id="retention">Retention</h2>
      <ul>
        <li>Account and subscription records: kept while the account exists.</li>
        <li>Usage logs: kept as long as needed for billing and support.</li>
        <li>Context profile: kept until you change or clear it.</li>
        <li>
          On deletion, everything tied to your user id is removed by cascade.
          Stripe retains invoice records separately, as tax law requires.
        </li>
      </ul>

      <h2 id="rights">Your rights</h2>
      <p>
        You can view and edit your context profile, usage and account details in
        the dashboard at any time. <strong>Account → Danger zone</strong> deletes
        the account and all associated records immediately and irreversibly. For
        an export or any other request, email us and we will respond within 30
        days.
      </p>

      <h2 id="cookies">Cookies</h2>
      <p>
        The site sets only what it needs to keep you signed in — session cookies
        issued by Supabase authentication. There is no advertising or
        cross-site tracking, which is why you are not being asked to dismiss a
        consent banner.
      </p>

      <h2 id="contact">Contact</h2>
      <p>
        Questions about this policy, or a request about your data: reach us
        through the <a href="/contact">contact page</a>.
      </p>
    </DocPage>
  );
}
