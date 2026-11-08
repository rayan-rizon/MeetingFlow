import { cn } from "@/lib/utils";

export function SectionBadge({
  children,
  className,
}: {
  children: string;
  className?: string;
}) {
  return (
    <span
      data-section-badge
      className={cn(
        "group relative inline-flex items-center gap-2 rounded-full border border-white/[0.12] bg-gradient-to-b from-white/[0.08] via-white/[0.03] to-white/[0.015] px-3.5 py-1 text-xs shadow-[inset_0_1px_0_0_rgba(255,255,255,0.2),0_4px_16px_rgba(0,0,0,0.45)] backdrop-blur-xl transition-[border-color,box-shadow,background-color] duration-200 ease-out hover:border-white/[0.22] hover:shadow-[inset_0_1px_0_0_rgba(255,255,255,0.3),0_6px_20px_rgba(0,0,0,0.6)] select-none",
        "[html[data-theme=light]_&]:border-brand-400/25 [html[data-theme=light]_&]:bg-white/95 [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:shadow-[0_2px_10px_rgba(255,85,0,0.06)] [html[data-theme=light]_&]:hover:border-brand-400/40 [html[data-theme=light]_&]:hover:shadow-[0_4px_14px_rgba(255,85,0,0.1)]",
        className,
      )}
    >
      {/* Directional top specular hairline reflection */}
      <span
        aria-hidden="true"
        className="pointer-events-none absolute inset-x-0 top-0 h-px rounded-t-full bg-gradient-to-r from-transparent via-white/[0.35] to-transparent [html[data-theme=light]_&]:hidden"
      />

      {/* Jewel-like live indicator pip */}
      <span className="relative flex size-1.5 shrink-0 items-center justify-center">
        <span className="size-1.5 rounded-full bg-brand-400 shadow-[0_0_8px_#ff5500] animate-pulse" />
      </span>

      {/* Refined optical typography */}
      <span className="text-[11.5px] font-semibold tracking-[-0.01em] text-zinc-200 transition-colors duration-200 group-hover:text-white [html[data-theme=light]_&]:text-[#171717] [html[data-theme=light]_&]:group-hover:text-brand-500">
        {children}
      </span>
    </span>
  );
}
