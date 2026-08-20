import Link from "next/link";
import { ArrowRight, Plus } from "lucide-react";

/**
 * The questions people actually ask before installing, answered on the page
 * rather than behind a support email.
 *
 * Kept deliberately distinct from the billing FAQ on /pricing: this one is
 * about what the product does, that one is about what it charges. Built on
 * native `<details>`, so it opens with no JavaScript and stays keyboard- and
 * screen-reader-navigable for free.
 */
const FAQS = [
  {
    q: "Can the other people on the call see it?",
    a: "No. The overlay is excluded from screen capture by the operating system itself, so it is absent from shared screens and from recordings. Nothing joins the meeting either — there is no extra participant in the list, because the app reads the audio your own machine is already playing.",
  },
  {
    q: "Which meeting apps does it work with?",
    a: "All of them. It captures system audio rather than integrating with any one platform's API, so Zoom, Google Meet, Teams, Webex, Slack huddles, Discord and ordinary phone calls played through your speakers all work the same way. There is no meeting link to paste and no calendar to connect.",
  },
  {
    q: "Does my audio leave my machine?",
    a: "Partly, and only while a meeting is running. On-device transcription keeps live text moving locally; the cloud pass that refines completed lines sends the microphone and system-audio lanes you selected over an authenticated, encrypted relay. You can turn the cloud pass off and run transcription entirely on-device whenever privacy matters more than final accuracy.",
  },
  {
    q: "What do you do with my resume and context?",
    a: "It is stored on your account so the desktop app can load it, and it is used to ground your answers. It is never used to train a model, and you can delete it at any time from the app.",
  },
  {
    q: "Which platforms can I install it on?",
    a: "macOS 13 Ventura or later, on both Apple silicon and Intel. The Windows build is in progress and is not available to download yet — the download page always reflects what is actually shipping.",
  },
  {
    q: "What happens when I run out of credits?",
    a: "Live answers stop until your allowance resets at the start of the next billing cycle. Nothing is charged automatically and no session is deleted. You can upgrade or add a non-expiring credit pack if a week turns out heavier than the plan you are on.",
  },
];

export function FAQ() {
  return (
    <section
      id="faq"
      className="mf-seam scroll-mt-24 border-b border-hairline-subtle bg-surface-sunken px-6 py-24 md:px-10"
    >
      <div className="mx-auto max-w-content">
        <div className="grid gap-12 lg:grid-cols-[minmax(0,22rem)_minmax(0,1fr)] lg:gap-16">
          {/* The heading sticks so the questions read as one continuous list. */}
          <div className="mf-enter lg:sticky lg:top-28 lg:self-start">
            <p className="mf-eyebrow mf-eyebrow-rule">Questions</p>
            <h2 className="mt-4 font-display text-[clamp(1.9rem,4vw,2.75rem)] leading-[1.1] font-extrabold tracking-tight text-ink">
              Before you install it
            </h2>
            <p className="mt-4 text-[15px] leading-relaxed text-ink-secondary">
              The six things people ask most. Billing questions live on the
              pricing page.
            </p>
            <Link
              href="/contact"
              className="mt-6 inline-flex items-center gap-2 text-[13px] font-semibold text-brand-300 transition-colors hover:text-brand-200"
            >
              Ask us something else
              <ArrowRight className="size-3.5" />
            </Link>
          </div>

          <dl className="mf-cascade border-t border-hairline-subtle">
            {FAQS.map((item) => (
              <details
                key={item.q}
                name="home-faq"
                className="group border-b border-hairline-subtle"
              >
                <summary className="flex cursor-pointer list-none items-start justify-between gap-6 py-5 text-left [&::-webkit-details-marker]:hidden">
                  <dt className="font-display text-[15px] font-bold text-ink transition-colors group-hover:text-brand-200">
                    {item.q}
                  </dt>
                  <span
                    aria-hidden="true"
                    className="mt-0.5 flex size-6 shrink-0 items-center justify-center rounded-full border border-hairline-subtle text-ink-tertiary transition-all duration-300 group-hover:border-brand-400/40 group-hover:text-brand-300 group-open:rotate-45 group-open:border-brand-400/40 group-open:text-brand-300"
                  >
                    <Plus className="size-3.5" />
                  </span>
                </summary>
                <dd className="mf-reveal pb-6 pr-12 text-[14px] leading-[1.75] text-ink-secondary">
                  {item.a}
                </dd>
              </details>
            ))}
          </dl>
        </div>
      </div>
    </section>
  );
}
