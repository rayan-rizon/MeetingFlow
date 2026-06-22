type BrandLogoProps = {
  className?: string;
  iconClassName?: string;
  textClassName?: string;
};

export function BrandLogo({
  className = "flex items-center gap-2.5",
  iconClassName = "h-8 w-8",
  textClassName = "text-white font-bold"
}: BrandLogoProps) {
  return (
    <div className={className} aria-label="Meeting Flow">
      <img
        src="/logo.png"
        alt=""
        aria-hidden="true"
        className={`${iconClassName} object-contain`}
      />
      <span className={textClassName}>Meeting Flow</span>
    </div>
  );
}
