type SectionBadgeProps = {
  children: string;
  className?: string;
};

export function SectionBadge({ children, className = "" }: SectionBadgeProps) {
  return (
    <span
      className={`inline-flex items-center gap-2 bg-[#fed104]/10 border border-[#fed104]/30 rounded-full px-4 py-1.5 ${className}`}
    >
      <span className="w-2 h-2 rounded-full bg-[#fed104] shadow-[0_0_8px_#fed104] animate-pulse" />
      <span
        className="text-[#fed104] uppercase"
        style={{ fontSize: "var(--label-large)", fontWeight: 500, letterSpacing: "0.05em" }}
      >
        {children}
      </span>
    </span>
  );
}