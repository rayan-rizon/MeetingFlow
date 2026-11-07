import {
  DiscordIcon,
  GoogleMeetIcon,
  SlackIcon,
  TeamsIcon,
  WebexIcon,
  ZoomIcon,
} from "@/components/ui/platform-icons";

const surfaces = [
  { name: "Zoom", icon: ZoomIcon, color: "text-[#2D8CFF]" },
  { name: "Google Meet", icon: GoogleMeetIcon, color: "text-[#00AC47]" },
  { name: "Microsoft Teams", icon: TeamsIcon, color: "text-[#5059C9]" },
  { name: "Cisco Webex", icon: WebexIcon, color: "text-[#00BC70]" },
  { name: "Slack Huddles", icon: SlackIcon, color: "text-[#ECB22E]" },
  { name: "Discord", icon: DiscordIcon, color: "text-[#5865F2]" },
];

export function LogoBar() {
  return (
    <section className="relative isolate border-y border-white/[0.04] bg-[#030305] bg-grain py-10 overflow-hidden [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-[#FFFBF5]">
      {/* ── Subtle Atmospheric Ambient Bridge ──────────────────────────────── */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
        <div className="absolute top-1/2 left-1/2 h-[120px] w-[700px] -translate-x-1/2 -translate-y-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.045),transparent_70%)] blur-2xl" />
        <div className="absolute inset-0 bg-lattice opacity-15" />
      </div>

      <div className="mx-auto max-w-content px-6 text-center">
        <p className="mf-enter-soft mb-6 inline-flex items-center gap-2 font-mono text-[11px] font-semibold uppercase tracking-[0.2em] text-ink-secondary [html[data-theme=light]_&]:text-[#52525B]">
          <span className="size-1.5 rounded-full bg-brand-400 shadow-[0_0_6px_rgba(255,85,0,0.8)]" />
          Works with every meeting app — zero bots required
          <span className="size-1.5 rounded-full bg-brand-400 shadow-[0_0_6px_rgba(255,85,0,0.8)]" />
        </p>
      </div>

      <div className="mask-rail relative overflow-hidden">
        {/* Driven by GSAP (LandingScrollReveal) so its speed follows the scroll. */}
        <div
          data-marquee
          data-marquee-copies={3}
          className="flex w-max items-center gap-6 pr-6"
        >
          {[...surfaces, ...surfaces, ...surfaces].map((item, i) => {
            const Icon = item.icon;
            return (
              <div
                key={`${item.name}-${i}`}
                aria-hidden={i >= surfaces.length}
                className="group flex items-center gap-3 rounded-full border border-white/[0.06] bg-[#0a0a0d] px-4 py-2 text-ink-secondary backdrop-blur-sm transition-all duration-300 hover:border-white/[0.12] hover:bg-[#111116] hover:text-white shadow-[0_2px_8px_rgba(0,0,0,0.35)] [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:text-[#52525B] [html[data-theme=light]_&]:shadow-[0_2px_8px_rgba(0,0,0,0.04)] [html[data-theme=light]_&]:hover:border-brand-400/30 [html[data-theme=light]_&]:hover:bg-[#FFF7ED] [html[data-theme=light]_&]:hover:text-[#171717]"
              >
                <span className="flex size-6 items-center justify-center shrink-0">
                  <Icon className="size-4 shrink-0 transition-transform duration-300 group-hover:scale-110" />
                </span>
                <span className="whitespace-nowrap font-display text-[13.5px] font-semibold tracking-[-0.01em]">
                  {item.name}
                </span>
              </div>
            );
          })}
        </div>
      </div>
    </section>
  );
}
