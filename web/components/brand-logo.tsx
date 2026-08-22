import Link from "next/link";
import Image from "next/image";
import { cn } from "@/lib/utils";

type BrandLogoProps = {
  href?: string;
  className?: string;
  iconClassName?: string;
  textClassName?: string;
};

export function BrandLogo({
  href,
  className = "flex items-center gap-2.5",
  iconClassName = "h-8 w-8",
  textClassName = "text-base font-bold text-white",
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
        className={cn("shrink-0 object-contain", iconClassName)}
      />
      <span className={textClassName}>Meeting Flow</span>
    </>
  );

  if (href) {
    return (
      <Link href={href} className={className} aria-label="Meeting Flow">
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
