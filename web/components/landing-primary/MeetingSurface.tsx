import { Phone } from "lucide-react";
import { FaMicrosoft } from "react-icons/fa";
import type { IconType } from "react-icons";
import {
  SiDiscord,
  SiGooglemeet,
  SiWebex,
  SiZoom,
} from "react-icons/si";

export type MeetingSurfaceName =
  | "Zoom"
  | "Google Meet"
  | "Microsoft Teams"
  | "Webex"
  | "Slack Huddles"
  | "Discord"
  | "Phone calls";

type SurfaceMeta = {
  icon?: IconType;
  tone: string;
  label: string;
};

const SURFACE_META: Record<MeetingSurfaceName, SurfaceMeta> = {
  Zoom: { icon: SiZoom, tone: "text-[#5b8cff]", label: "Zoom" },
  "Google Meet": { icon: SiGooglemeet, tone: "text-[#34a853]", label: "Google Meet" },
  "Microsoft Teams": { icon: FaMicrosoft, tone: "text-[#9b8cff]", label: "Microsoft Teams" },
  Webex: { icon: SiWebex, tone: "text-[#36c6b8]", label: "Webex" },
  "Slack Huddles": { tone: "text-[#e891b5]", label: "Slack Huddles" },
  Discord: { icon: SiDiscord, tone: "text-[#7f8cff]", label: "Discord" },
  "Phone calls": { tone: "text-brand-300", label: "Phone calls" },
};

export function SurfaceIcon({
  name,
  size = 16,
  framed = true,
}: {
  name: MeetingSurfaceName;
  size?: number;
  framed?: boolean;
}) {
  const { icon: Icon, tone, label } = SURFACE_META[name];
  const mark = Icon ? (
    <Icon aria-hidden="true" size={size} />
  ) : name === "Phone calls" ? (
    <Phone aria-hidden="true" style={{ width: size, height: size }} strokeWidth={2.25} />
  ) : (
    <span aria-hidden="true" className="text-[0.7em] font-bold">#</span>
  );

  return (
    <span
      aria-label={label}
      className={`inline-flex shrink-0 items-center justify-center ${tone} ${
        framed ? "size-7 rounded-[9px] bg-white/[0.06] ring-1 ring-white/[0.08]" : ""
      }`}
    >
      {mark}
    </span>
  );
}

export function MeetingSurfacePill({
  name,
  compact = false,
}: {
  name: MeetingSurfaceName;
  compact?: boolean;
}) {
  return (
    <span
      className={`inline-flex shrink-0 items-center gap-2 rounded-full border border-white/[0.08] bg-white/[0.025] text-ink-secondary transition-colors duration-200 hover:border-white/[0.16] hover:bg-white/[0.05] ${
        compact ? "px-2.5 py-1.5 text-[11px]" : "px-3 py-2 text-[12px]"
      }`}
    >
      <SurfaceIcon name={name} size={compact ? 13 : 14} />
      <span>{name}</span>
    </span>
  );
}

export const MEETING_SURFACES: MeetingSurfaceName[] = [
  "Zoom",
  "Google Meet",
  "Microsoft Teams",
  "Webex",
  "Slack Huddles",
  "Discord",
  "Phone calls",
];
