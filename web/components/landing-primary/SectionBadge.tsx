type SectionBadgeProps = {
  children: string;
  className?: string;
};

export function SectionBadge({ children, className = "" }: SectionBadgeProps) {
  return (
    <span
      className={`inline-flex items-center gap-2 bg-[#f6a50d]/10 border border-[#f6a50d]/30 rounded-full px-4 py-1.5 ${className}`}
    >
      <span className="w-2 h-2 rounded-full bg-[#f6a50d] shadow-[0_0_8px_#f6a50d] animate-pulse" />
      <span
        className="text-[#f6a50d] uppercase"
        style={{ fontSize: "var(--label-large)", fontWeight: 500, letterSpacing: "0.05em" }}
      >
        {children}
      </span>
    </span>
  );
}