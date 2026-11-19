import type { Metadata } from "next";
import { pageMetadata } from "@/lib/seo";
import { DocPage } from "@/components/site/doc-page";
import { LEGAL_ENTITY } from "@/lib/legal";

export const metadata: Metadata = pageMetadata({
  title: "Privacy Policy: Meeting Audio & Personal Data",
  description:
    "Read the Meeting Flow privacy policy for meeting audio, transcripts, AI providers and account data. Learn about retention, deletion and your privacy rights.",
  path: "/privacy",
});

const TOC = [
  { id: "summary", label: "Summary" },
  { id: "controller", label: "Who we are" },
  { id: "audio", label: "Meeting audio" },
  { id: "collect", label: "What we collect" },
  { id: "calendar", label: "Calendars" },
  { id: "basis", label: "Why we may hold it" },
  { id: "processors", label: "Processors" },
  { id: "transfers", label: "International transfers" },
  { id: "retention", label: "Retention" },
  { id: "security", label: "Security" },
  { id: "rights", label: "Your rights" },
  { id: "children", label: "Children" },
  { id: "cookies", label: "Cookies" },
  { id: "breach", label: "Breach notification" },
  { id: "changes", label: "Changes" },
  { id: "contact", label: "Contact" },
];

export default function PrivacyPage() {
  return (
    <DocPage
      eyebrow="Legal"
      title="Privacy policy"
      intro="Meeting Flow listens to meetings, so the honest version of this page matters more than the boilerplate. Here is exactly what is collected, where your audio goes, who else touches it, and how to get rid of it."
      updated="19 October 2026"
      toc={TOC}
    >
      <h2 id="summary">Summary</h2>
      <ul>
        <li>
          <strong>Your meeting audio is streamed to a transcription provider</strong>{" "}
          on the default settings. It is relayed through our server, transcribed,
          and discarded. We do not record or store it.
        </li>
        <li>
          You can switch to an on-device engine in settings, and then no audio
          leaves your machine at all.
        </li>
        <li>Transcripts are not stored on our servers. Meeting reports are built and kept on your device.</li>
        <li>
          If you connect a Google or Outlook calendar, we read your events to
          show today&apos;s meetings. We store only an encrypted access key, never
          your events, and you can disconnect at any time.
        </li>
        <li>We never sell personal data, and we do not use your content to train models.</li>
        <li>You can delete your account and everything attached to it from the dashboard, immediately.</li>
      </ul>

      <h2 id="controller">Who we are</h2>
          <p>
        {LEGAL_ENTITY.name} ({LEGAL_ENTITY.jurisdiction}) is the data controller
        for the personal data described here. You can reach us at{" "}
        <a href={`mailto:${LEGAL_ENTITY.privacyEmail}`}>{LEGAL_ENTITY.privacyEmail}</a>{" "}
        or through the <a href="/contact">contact page</a>.
      </p>

      <h2 id="audio">Meeting audio and transcripts</h2>
      <p>
        This is the part most people are here for, so it is first and it is
        specific.
      </p>
      <h3>On the default setting, audio is sent to a provider</h3>
      <p>
        Meeting Flow ships with live cloud transcription selected, because it is
        the only engine fast enough to detect that a speaker has finished and
        start an answer immediately. On that setting, the audio lanes you have
        enabled — your microphone, the other party&rsquo;s system audio, or both —
        are streamed over an authenticated, encrypted relay we operate, and
        forwarded to the speech-to-text provider for the engine you selected
        (<strong>Deepgram</strong>, <strong>Soniox</strong> or <strong>AssemblyAI</strong>)
        for transcription.
      </p>
      <ul>
        <li>The stream is transcribed in real time and is not written to disk by us.</li>
        <li>We do not retain the audio, and we do not retain the resulting transcript on our servers.</li>
        <li>
          Our relay exists so the provider credential never reaches your
          computer. It passes audio through; it does not archive it.
        </li>
        <li>
          A lane nobody is speaking into disconnects automatically. This is
          primarily a cost measure, but it also means silence is not transmitted.
        </li>
      </ul>

      <h3>You can turn that off</h3>
      <p>
        <strong>Settings → Speech Recognition</strong> offers an on-device
        engine (a local Whisper model). With it selected, audio is processed in memory on your own hardware and never transmitted.
        The settings screen labels each engine with whether audio leaves your
        machine, and the app indicates when a cloud engine is active during a
        meeting.
      </p>

      <h3>Answer generation</h3>
      <p>
        To produce an answer, the app sends the relevant transcript text and your
        context profile to a model provider. It does not send audio, your email,
        your name, or billing details. If you use screen capture, the image of
        the window <em>you explicitly selected</em> is sent to a vision model for
        that single request and is not stored.
      </p>

      <h2 id="collect">What we collect</h2>
      <h3>Account data</h3>
      <ul>
        <li>Email address and display name, to sign you in and contact you about your account.</li>
        <li>
          Email confirmation status. Confirming your address is required before
          AI features unlock, which is how we keep automated signups from
          draining the free allowance.
        </li>
        <li>Country and currency preference, to show and charge the right price.</li>
        <li>A Stripe customer identifier. Card details are held by Stripe, never by us.</li>
      </ul>

      <h3>Context you provide</h3>
      <ul>
        <li>
          The role, company, job description, résumé text and notes you enter on
          your context profile. This is the material the assistant reasons from,
          and you can clear it at any time.
        </li>
      </ul>

      <h3>Usage data</h3>
      <ul>
        <li>
          Per-request records: request type, which model answered, token counts,
          audio duration and credit cost. These enforce your plan limits and
          power the usage charts in your dashboard.{" "}
          <strong>They contain no transcript text.</strong>
        </li>
        <li>
          Rate-limit counters, so a runaway client cannot exhaust your allowance
          or degrade the service for others.
        </li>
        <li>
          Session records: meeting type, duration, and how many questions were
          answered. <strong>Transcript content is not included.</strong>
        </li>
        <li>
          Service health events: which provider handled a request, whether it
          succeeded, and how long it took.
        </li>
      </ul>

      <h2 id="calendar">Calendars</h2>
      <p>
        You can show today&apos;s meetings in the app and start each one with its
        type, company and agenda already filled in. This is optional and off until
        you turn it on. There are two ways to do it.
      </p>

      <h3>The calendars already on your Mac</h3>
      <ul>
        <li>
          The macOS app can read the calendars set up in the Calendar app, after
          you grant access in the macOS permission prompt. Events are read on
          your device and are not sent to us.
        </li>
      </ul>

      <h3>Google Calendar and Outlook accounts you connect</h3>
      <ul>
        <li>
          <strong>What we ask for.</strong> Read-only access to your calendar
          events (Google: <code>calendar.events.readonly</code>; Microsoft:{" "}
          <code>Calendars.Read</code>), and your account email so we can show
          which account is connected. We cannot create, change or delete events.
        </li>
        <li>
          <strong>What we store.</strong> An encrypted refresh token, the
          connected account&apos;s email address and the connection status. We do
          not store your events: they are fetched when the app asks, passed to
          your device, and discarded.
        </li>
        <li>
          <strong>What we read.</strong> For each event of the day: title, start
          and end time, attendees&apos; names and email addresses, location, and
          the start of the description (used to find a Zoom, Meet or Teams link).
        </li>
        <li>
          <strong>Disconnecting.</strong> Disconnect any account in the app under
          Meetings, then the Today menu, then Manage calendars. We delete the
          stored token and revoke it with Google. You can also remove Meeting Flow
          at{" "}
          <a href="https://myaccount.google.com/permissions">myaccount.google.com/permissions</a>{" "}
          or{" "}
          <a href="https://account.microsoft.com/privacy/app-access">account.microsoft.com/privacy/app-access</a>.
          Deleting your Meeting Flow account removes every stored connection.
        </li>
      </ul>

      <h3>How calendar data is used, either way</h3>
      <ul>
        <li>
          <strong>How it is used.</strong> To show your meetings and to fill in
          your context profile when you press Start on one: its type, the other
          side&apos;s company (taken from attendees&apos; email domains) and an
          agenda line made from the title and attendees. That profile is stored
          on your device and, for paid accounts using device sync, in your account. It is sent to our
          model providers only to generate answers during a meeting you start.
        </li>
        <li>
          <strong>Optional AI for unclear meetings.</strong> Most meetings are
          recognised on your device from their title and who is invited. If you
          turn on &ldquo;Use AI for unclear meetings&rdquo; (off by default, paid
          plans only), then for an event that is not clear we send our AI service
          its title, its length and the company domains of the other people
          invited, and it replies with one word: the kind of meeting. We never
          send names, email addresses, notes, locations or meeting links. The
          request is used only to give you that label, is not used to train
          models, and uses a small amount of your credits. You can turn it off at
          any time.
        </li>
        <li>
          <strong>What we do not do.</strong> We do not sell calendar data, use it
          for advertising, let people read it, or use it to train models. We do
          not use it for anything other than the features described here.
        </li>
      </ul>

      <p>
        Meeting Flow&apos;s use and transfer to any other app of information
        received from Google APIs will adhere to the{" "}
        <a href="https://developers.google.com/terms/api-services-user-data-policy">
          Google API Services User Data Policy
        </a>
        , including the Limited Use requirements.
      </p>

      <h2 id="basis">Why we may hold it</h2>
      <p>
        For users in the UK, EU and other regions with equivalent law, our legal
        bases under Article 6 GDPR are:
      </p>
      <ul>
        <li>
          <strong>Contract</strong> — account data, subscription state, usage
          counters and audio processing during a meeting. Without these we cannot
          provide the service you signed up for.
        </li>
        <li>
          <strong>Legitimate interests</strong> — rate limiting, abuse
          prevention, service health monitoring and security logging. We have
          balanced these against your rights and kept the data minimal and
          non-content.
        </li>
        <li>
          <strong>Legal obligation</strong> — invoice and tax records retained
          by our payment processor.
        </li>
      </ul>
      <p>
        We do not rely on consent for the processing above, and we do not carry
        out automated decision-making that produces legal or similarly
        significant effects.
      </p>

      <h2 id="processors">Processors</h2>
      <ul>
        <li>
          <strong>Supabase</strong> — database, authentication, edge functions
          and the transcription relay. Holds your account, subscription and usage
          records. Project region: Singapore (ap-southeast-1).
        </li>
        <li>
          <strong>Deepgram, Soniox and AssemblyAI</strong> — live speech-to-text.
          Whichever engine you select receives meeting audio while a cloud engine
          is in use. They receive no account identifiers.
        </li>
        <li>
          <strong>OpenRouter and its transcription models (including Microsoft
          MAI-Transcribe)</strong> — batch speech-to-text for short recordings
          and for recovering audio a live lane missed. Receives that audio only.
        </li>
        <li>
          <strong>Model providers (OpenAI, Anthropic, DeepSeek, Zhipu AI and the
          other models reached through OpenRouter, including Baseten and Typesafe
          for conversation-turn decisions)</strong> — receive
          transcript text, your context profile, and any screenshot you
          deliberately capture, in order to generate an answer. They receive no
          email, name or billing information. Our provider routing is configured
          to decline data collection for training where the provider offers that
          control.
        </li>
        <li>
          <strong>Stripe</strong> — payments, invoices and the customer portal.
          Receives your email and billing details directly.
        </li>
        <li>
          <strong>Voyage AI</strong> — turns the reference documents you attach to a
          profile into search vectors. Receives the text of those documents.
        </li>
        <li>
          <strong>Cloudflare</strong> — website hosting, delivery, bot protection
          (Turnstile) and rate limiting. Receives request metadata and logs.
          Global edge network.
        </li>
        <li>
          <strong>Resend</strong> — account and billing emails. Receives your
          email address and the message.
        </li>
        <li>
          <strong>Sentry</strong> — error reports from the site and app. Contains
          stack traces and a user id, not transcript content. United States.
        </li>
      </ul>
      <p>
        Meeting audio only ever reaches Supabase, whose relay passes it through
        without storing it, and the speech-to-text provider for the engine you
        selected (live engines: Deepgram, Soniox or AssemblyAI; batch recovery:
        OpenRouter&rsquo;s transcription models). It reaches them only while a
        cloud transcription engine is selected. Everyone else receives text.
        Selecting an on-device engine removes all of them from the path.
      </p>
      <p>
        Model and speech providers operate primarily in the United States;
        Stripe in the United States and Ireland. We will update this page before
        adding a processor that receives personal data.
      </p>
      <p>
        We do not sell personal data, and we do not share it for cross-context
        behavioural advertising.
      </p>

      <h2 id="transfers">International transfers</h2>
      <p>
        Our processors operate in several countries, including the United States.
        Where personal data leaves the UK or EEA, transfers are covered by the
        processor&rsquo;s Standard Contractual Clauses or an equivalent approved
        mechanism, as set out in their own data processing terms.
      </p>

      <h2 id="retention">Retention</h2>
      <ul>
        <li><strong>Meeting audio</strong> — not retained. Processed in transit and discarded.</li>
        <li><strong>Transcripts</strong> — not retained on our servers. Anything kept locally is on your device and under your control.</li>
        <li><strong>Account and subscription records</strong> — for as long as the account exists.</li>
        <li><strong>Usage and billing counters</strong> — 24 months, for billing accuracy, support and dispute resolution.</li>
        <li><strong>Service health events</strong> — 90 days.</li>
        <li><strong>Calendar connections</strong> — the encrypted token and account email, until you disconnect or delete your account. Events are not stored.</li>
        <li><strong>Profiles and device sync</strong> — profiles remain encrypted on your device. Paid accounts also store profile text (including CV text and meeting context) and selected shared preferences in our Supabase database to make them available on the web, Mac and Windows. This does not upload audio or meeting history. Synced content is retained until you delete the profile or account; access pauses when your paid entitlement ends. Deleted profile content is removed from the live sync record, with a content-free deletion marker retained to sync the deletion. Daily database backups may retain earlier data for their configured retention period.</li>
        <li>
          <strong>On deletion</strong> — everything tied to your user id is
          removed by cascade. Stripe retains invoice records separately, as tax
          law requires.
        </li>
      </ul>

      <h2 id="security">Security</h2>
      <ul>
        <li>All traffic to our servers and providers is encrypted in transit (TLS 1.3 for the audio relay).</li>
        <li>
          Provider API keys are held only in server-side edge functions. They are
          never delivered to the desktop app, which is why transcription is
          relayed rather than connected directly.
        </li>
        <li>Database access is constrained by row-level security, so one account cannot read another&rsquo;s records.</li>
        <li>Screen capture only happens when you trigger it, or when a phone you have paired with Companion mode asks for it. It can capture a window, an area or a whole display, and the image is sent only to the model provider that reads it.</li>
      </ul>
      <p>
        No system is perfectly secure, and we do not claim otherwise.
      </p>

      <h2 id="rights">Your rights</h2>
      <p>
        Depending on where you live, you may have the right to access, correct,
        delete, port, restrict or object to our processing of your personal data,
        and to withdraw consent where we rely on it. California residents have
        equivalent rights under the CCPA/CPRA, including the right not to be
        discriminated against for exercising them.
      </p>
      <p>
        You can view usage and account details in the dashboard, and view or edit
        your context profiles in the desktop app or, on paid plans, in Profiles & Sync on the web. <strong>Account → Danger zone</strong> deletes
        the account and its server records immediately and irreversibly; clear local
        app data separately on each device. For
        an export or any other request, email{" "}
        <a href={`mailto:${LEGAL_ENTITY.privacyEmail}`}>{LEGAL_ENTITY.privacyEmail}</a>{" "}
        and we will respond within 30 days. If you are unhappy with our response,
        you may complain to your local data protection authority.
      </p>

      <h2 id="children">Children</h2>
      <p>
        Meeting Flow is not intended for anyone under 16, and we do not knowingly
        collect data from children. If you believe a child has created an
        account, contact us and we will delete it.
      </p>

      <h2 id="cookies">Cookies</h2>
      <p>
        The site uses Supabase session cookies to keep you signed in, preference
        cookies, and, when website analytics are enabled, a short-lived download
        cookie to avoid counting repeat installer requests within 30 minutes.
        Analytics and marketing tracking are enabled by default for new public
        website visitors. Our cookie banner stays visible so you can reject
        them or customize your choices. We respect your saved choices.
      </p>
      <p>
        If you allow analytics, Google Analytics measures visits to our public
        website and clicks on app installer links. If you allow marketing, Meta
        Pixel measures those visits and download clicks to help us understand
        advertising performance. A download click does not prove that an app
        was installed. These tools may process device, browser, network and
        referral information and use cookies. We do not send meeting audio,
        transcripts, names, emails or card details to these tools.
        Our private dashboard and account pages are excluded from browser tracking.
      </p>
      <p>
        Our own software dashboard records installer requests by platform and
        offered version when website analytics are enabled. Download counts are
        aggregate and are not linked to your account. These records are kept for up to 180 days.
        Updated desktop apps also report their platform, architecture, version,
        build and a random local installation ID when signed in, then approximately
        every 15 minutes while running. This measures app presence, separately
        from completed meeting sessions; it does not include audio, transcripts,
        screen contents, raw IP addresses or hardware identifiers. Detailed app
        activity is kept for up to 180 days. The first and latest app check-in
        for an account and installation remain until the account is deleted.
        These first-party app records are not sent to advertising providers.
      </p>
      <p>
        Optional purchase measurement is a separate choice in your account
        settings, disabled by default. If you enable it, our server sends future
        confirmed purchase amounts, currency, product and transaction IDs to
        Google Analytics and/or Meta, along with the relevant browser identifiers.
        This covers desktop and website purchases and renewals. You can withdraw
        either choice in your account settings. We maintain our own payment
        records to provide purchases regardless of these optional choices.
      </p>
      <p>
        You can reject optional tracking or change your choices using Cookie
        preferences at the bottom of our public pages. Withdrawing a choice
        stops future tracking; it does not delete information already received
        by a provider. Learn more in the{" "}
        <a href="https://policies.google.com/privacy">Google privacy policy</a>{" "}
        and the <a href="https://www.facebook.com/privacy/policy/">Meta privacy policy</a>.
      </p>

      <h2 id="breach">Breach notification</h2>
      <p>
        If a breach affects your personal data and is likely to result in a risk
        to your rights, we will notify the relevant supervisory authority within
        72 hours of becoming aware of it, and tell you directly without undue
        delay where the risk is high.
      </p>

      <h2 id="changes">Changes to this policy</h2>
      <p>
        We may update this page. Material changes — particularly any change to
        where your audio goes — will be announced by email or in the app before
        they take effect, and the date at the top of this page will change.
      </p>

      <h2 id="contact">Contact</h2>
      <p>
        Questions about this policy, or a request about your data:{" "}
        <a href={`mailto:${LEGAL_ENTITY.privacyEmail}`}>{LEGAL_ENTITY.privacyEmail}</a>{" "}
        or the <a href="/contact">contact page</a>.
      </p>
    </DocPage>
  );
}
