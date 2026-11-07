import Link from "next/link";
import Image from "next/image";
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
      <Image
        src="/logo.svg"
        alt="Meeting Flow"
        width={32}
        height={32}
        priority
        unoptimized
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
