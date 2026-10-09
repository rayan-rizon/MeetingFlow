export type Tone = "brand" | "blue" | "purple" | "emerald";

export const TONE: Record<
  Tone,
  { chip: string; glow: string; dot: string; text: string }
> = {
  brand: {
    chip: "border-brand-400/25 bg-brand-400/10 text-brand-300",
    glow: "rgb(255 85 0 / 0.22)",
    dot: "bg-brand-400",
    text: "text-brand-300",
  },
  blue: {
    chip: "border-blue-500/25 bg-blue-500/10 text-blue-400",
    glow: "rgb(59 130 246 / 0.2)",
    dot: "bg-blue-400",
    text: "text-blue-400",
  },
  purple: {
    chip: "border-purple-500/25 bg-purple-500/10 text-purple-400",
    glow: "rgb(168 85 247 / 0.2)",
    dot: "bg-purple-400",
    text: "text-purple-400",
  },
  emerald: {
    chip: "border-emerald-500/25 bg-emerald-500/10 text-emerald-400",
    glow: "rgb(16 185 129 / 0.18)",
    dot: "bg-emerald-400",
    text: "text-emerald-400",
  },
};
