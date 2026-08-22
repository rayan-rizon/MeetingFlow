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
        "inline-flex items-center gap-2 rounded-full border border-brand-400/25 bg-brand-400/[0.08] px-3 py-0.5 leading-tight",
        className,
      )}
    >
      <span className="relative flex size-1.5">
        <span className="absolute inline-flex size-full animate-ping rounded-full bg-brand-400 opacity-70" />
        <span className="relative inline-flex size-1.5 rounded-full bg-brand-400" />
      </span>
      <span className="font-badge text-[11.5px] font-semibold tracking-wide text-brand-300">
        {children}
      </span>
    </span>
  );
}
