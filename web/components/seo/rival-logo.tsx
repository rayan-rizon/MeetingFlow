import Image from "next/image";
import { cn } from "@/lib/utils";

/** Each product's own icon, taken from its site. Meeting Flow uses its brand mark. */
const LOGOS: Record<string, string> = {
  "Meeting Flow": "/brand/logo-64.webp",
  Cluely: "/logos/cluely.webp",
  "Final Round AI": "/logos/final-round-ai.webp",
  "Interview Coder": "/logos/interview-coder.webp",
  "Interview Copilot": "/logos/interview-copilot.webp",
  "Parakeet AI": "/logos/parakeet-ai.webp",
};

/** Cluely's icon is a white mark on transparent, so it gets a dark tile to show on any theme. */
const DARK_TILE = new Set(["Cluely"]);

export function RivalLogo({ name, size = 24, className }: { name: string; size?: number; className?: string }) {
  const src = LOGOS[name];
  if (!src) return null;
  return (
    <Image
      src={src}
      alt={`${name} logo`}
      width={size}
      height={size}
      className={cn("shrink-0 rounded-[22%] object-contain", DARK_TILE.has(name) && "box-border bg-zinc-900", className)}
      style={{ width: size, height: size, ...(DARK_TILE.has(name) ? { padding: Math.round(size * 0.18) } : null) }}
    />
  );
}
