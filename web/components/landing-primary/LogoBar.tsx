const surfaces = [
  "Zoom",
  "Google Meet",
  "Microsoft Teams",
  "Webex",
  "Slack Huddles",
  "Discord",
  "Phone calls",
];

/**
 * Not a customer-logo wall — these are the meeting surfaces the app can hear.
 * It captures system audio rather than integrating with an API, so it works
 * with anything that plays sound. That is the claim being made.
 *
 * The marquee is a pure CSS translate over a doubled list; the second copy is
 * aria-hidden so screen readers do not read every name twice.
 */
export function LogoBar() {
  return (
    <section className="border-y border-hairline-subtle bg-surface-sunken py-10">
      <h2 className="mf-enter-soft mb-7 text-center font-mono text-[11px] font-semibold uppercase tracking-[0.18em] text-ink-faint">
        Hears any call — no bot joins the meeting
      </h2>

      <div className="mask-rail relative overflow-hidden">
        <div className="flex w-max animate-marquee gap-12 pr-12 motion-reduce:animate-none">
          {[...surfaces, ...surfaces].map((name, i) => (
            <span
              key={`${name}-${i}`}
              aria-hidden={i >= surfaces.length}
              className="whitespace-nowrap font-display text-[1.05rem] font-bold tracking-[0.02em] text-ink-faint"
            >
              {name}
            </span>
          ))}
        </div>
      </div>
    </section>
  );
}
