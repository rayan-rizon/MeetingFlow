import Link from "next/link";
import { BrandMark } from "@/components/brand-mark";
import { cn } from "@/lib/utils";

type BrandLogoProps = {
  href?: string;
  className?: string;
  iconClassName?: string;
  textClassName?: string;
  onClick?: (e: React.MouseEvent<HTMLAnchorElement>) => void;
};

export function BrandLogo({
  href = "/",
  className = "flex items-center gap-2.5",
  iconClassName = "h-8 w-8",
  textClassName = "text-base font-bold text-ink",
  onClick,
}: BrandLogoProps) {
  const content = (
    <>
      <BrandMark
        alt="Meeting Flow"
        size={32}
        priority
        className={cn("shrink-0 object-contain pointer-events-none select-none", iconClassName)}
      />
      <span className={cn("select-none font-display inline-flex items-center gap-1", textClassName)}>
        <span className="text-ink">Meeting</span>
        <span className="text-brand-400">Flow</span>
      </span>
    </>
  );

  if (href) {
    return (
      <Link
        href={href}
        onClick={onClick}
        className={cn("cursor-pointer", className)}
        aria-label={href === "/" ? "Meeting Flow homepage" : "Meeting Flow"}
      >
        {content}
      </Link>
    );
  }

  return (
    <div className={className} aria-label="Meeting Flow">
      {content}
    </div>
  );
}
