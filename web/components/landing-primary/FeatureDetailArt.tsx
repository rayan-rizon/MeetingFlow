import Image from "next/image";
import { featureIllustrations } from "@/lib/feature-illustrations";
import { GoogleMeetIcon, SlackIcon, TeamsIcon, WebexIcon, ZoomIcon } from "@/components/ui/platform-icons";

const platforms = [
  { name: "Zoom", Icon: ZoomIcon },
  { name: "Google Meet", Icon: GoogleMeetIcon },
  { name: "Teams", Icon: TeamsIcon },
  { name: "Webex", Icon: WebexIcon },
  { name: "Slack", Icon: SlackIcon },
];

function AppLogos() {
  return (
    <div className="flex w-full max-w-[240px] justify-center gap-2">
      {platforms.map(({ name, Icon }) => (
        <span key={name} className="flex aspect-square w-[16%] items-center justify-center rounded-lg border border-white/10 bg-white/5 [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:shadow-xs">
          <Icon size={19} />
        </span>
      ))}
    </div>
  );
}

export function FeatureDetailArt({ variant }: { variant: "platforms" | keyof typeof featureIllustrations }) {
  if (variant === "platforms") {
    return (
      <div aria-hidden="true" className="flex aspect-video items-center justify-center border-b border-white/[0.07] bg-[#16161b] [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-[#FFF7ED] px-3">
        <AppLogos />
      </div>
    );
  }

  const illustration = featureIllustrations[variant];

  return (
    <picture className="block">
      <source
        srcSet={`${illustration.small} 320w, ${illustration.src} 640w`}
        sizes="auto, (min-width: 1280px) 280px, (min-width: 1024px) 22vw, (min-width: 640px) 45vw, calc(100vw - 32px)"
      />
      <Image
        unoptimized
        loading="lazy"
        src={illustration.src}
        width={640}
        height={360}
        alt={illustration.alt}
        className="block aspect-video w-full border-b border-white/[0.07] [html[data-theme=light]_&]:border-black/[0.06] object-cover"
      />
    </picture>
  );
}
