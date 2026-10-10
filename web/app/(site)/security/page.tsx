import type { Metadata } from "next";
import { DocPage } from "@/components/site/doc-page";
import { keywordsFor, pageMetadata } from "@/lib/seo";

export const metadata: Metadata = pageMetadata({
  title: "Private AI Meeting Assistant: Security & Data",
  description:
    "Learn how Meeting Flow handles audio, local Whisper transcription and cloud AI requests. Review account security, screen-share privacy and data controls.",
  path: "/security",
  keywords: keywordsFor("security"),
});

const TOC = [
  { id: "audio", label: "Audio handling" },
  { id: "overlay", label: "Overlay isolation" },
  { id: "data", label: "Data isolation" },
  { id: "auth", label: "Authentication" },
  { id: "payments", label: "Payments" },
  { id: "disclosure", label: "Vulnerability reports" },
];

export default function SecurityPage() {
  return (
    <DocPage
      eyebrow="Trust"
      title="Security overview"
      intro="A tool that listens to your meetings should be specific about where the audio goes and who can read what. This page describes the actual controls in place."
      updated="10 August 2026"
      toc={TOC}
    >
      <h2 id="audio">Audio handling</h2>
      <ul>
        <li>
          <strong>By default, transcription is a cloud service.</strong> The app
          ships with live streaming transcription selected because it is the only
          engine that can tell a speaker has finished in time to answer. On that
          setting the audio lanes you enable are streamed over an authenticated,
          TLS 1.3 relay we operate and forwarded to Deepgram. The audio is
          transcribed in transit and is not recorded or stored by us.
        </li>
        <li>
          <strong>You can make it fully on-device.</strong> Settings → Speech
          Recognition offers a local Whisper model and macOS dictation. With
          either selected, audio frames are processed in memory on your own
          hardware and nothing is transmitted. The picker labels each engine with
          whether audio leaves your machine.
        </li>
        <li>
          The relay exists so the provider credential never reaches your
          computer. It passes audio through; it does not archive it. Lanes nobody
          is speaking into disconnect on their own, so silence is not
          transmitted.
        </li>
        <li>
          Generating an answer sends transcript <em>text</em> and your context
          profile to the answer model. Audio is never part of that request.
        </li>
      </ul>

      <h2 id="overlay">Overlay isolation</h2>
      <p>
        The response overlay sets the platform&rsquo;s screen-capture exclusion
        flag, so it is omitted from screen shares, recordings and screenshots
        taken by conferencing software. This is a window-level property, not a
        visual trick — the compositor never hands the overlay to the capture
        stream.
      </p>

      <h2 id="data">Data isolation</h2>
      <ul>
        <li>
          Every table holding account data has row-level security enabled, with
          policies scoped to <code>auth.uid()</code>. A user&rsquo;s token can
          only ever read that user&rsquo;s rows.
        </li>
        <li>
          Staff access is a separate, explicit role stored in its own table.
          Nobody can grant themselves that role through the public API.
        </li>
        <li>
          Administrative queries run through <code>SECURITY DEFINER</code>{" "}
          functions that re-check the caller&rsquo;s role in their own body, so
          being able to call one is not the same as being allowed to use it.
        </li>
        <li>
          Data is encrypted in transit (TLS) and at rest by the database
          provider.
        </li>
      </ul>

      <h2 id="auth">Authentication</h2>
      <ul>
        <li>
          Sessions use short-lived JWTs with refresh tokens held in
          <code>HttpOnly</code> cookies, refreshed server-side on each request.
        </li>
        <li>Passwords are hashed by the auth provider; we never see them.</li>
        <li>
          Password resets are one-time links sent to the address on the account.
        </li>
      </ul>

      <h2 id="payments">Payments</h2>
      <p>
        Stripe handles checkout, cards and invoices. Card numbers never reach our
        servers, and subscription state is reconciled from signed Stripe webhooks
        rather than from anything the browser reports.
      </p>

      <h2 id="disclosure">Reporting a vulnerability</h2>
      <p>
        If you find a security issue, tell us before telling anyone else. Send
        the details through the <a href="/contact">contact page</a> with
        &ldquo;Security&rdquo; as the subject and enough information to reproduce
        it. We aim to acknowledge within two business days and will keep you
        updated until it is resolved. Please do not run automated scans against
        production or access data that is not yours.
      </p>
    </DocPage>
  );
}
