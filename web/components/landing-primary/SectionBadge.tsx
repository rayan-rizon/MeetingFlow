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
      className={cn(
        "inline-flex items-center gap-2.5 rounded-full border border-white/[0.08] bg-zinc-900/80 px-3.5 py-1 leading-tight shadow-[0_2px_8px_rgba(0,0,0,0.3)] backdrop-blur-md",
        className,
      )}
    >
      <span className="relative flex size-1.5">
        <span className="absolute inline-flex size-full animate-ping rounded-full bg-brand-400 opacity-75" />
        <span className="relative inline-flex size-1.5 rounded-full bg-brand-400 shadow-[0_0_8px_rgba(255,85,0,0.9)]" />
      </span>
      <span className="font-badge text-[11.5px] font-bold tracking-wide uppercase text-brand-300">
        {children}
      </span>
    </span>
  );
}
