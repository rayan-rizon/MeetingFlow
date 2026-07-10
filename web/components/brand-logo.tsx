import Link from "next/link";
import Image from "next/image";

type BrandLogoProps = {
  href?: string;
  className?: string;
  iconClassName?: string;
  textClassName?: string;
};

export function BrandLogo({
  href,
  className = "flex items-center gap-2.5",
  iconClassName = "h-9 w-9",
  textClassName = "text-lg font-bold text-white"
}: BrandLogoProps) {
  const content = (
    <>
      <Image
        src="/logo.png"
        alt=""
        aria-hidden="true"
        width={144}
        height={144}
        className={`${iconClassName} object-contain`}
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
