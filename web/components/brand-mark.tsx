import Image from "next/image";
import { cn } from "@/lib/utils";

const widths = [32, 64, 96, 128, 192, 256, 512];
const sources = widths.map(width => `/brand/logo-${width}.webp ${width}w`).join(", ");

/** Pre-sized, cached WebP assets avoid runtime image transforms for tiny logos. */
export function BrandMark({ size = 32, alt = "", className, priority = false }: {
  size?: number;
  alt?: string;
  className?: string;
  priority?: boolean;
}) {
  return (
    <picture className="contents">
      <source type="image/webp" srcSet={sources} sizes={`${size}px`} />
      <Image src="/brand/logo-128.webp" alt={alt} width={size} height={size}
        loading={priority ? "eager" : "lazy"} fetchPriority={priority ? "high" : undefined} unoptimized className={cn("object-contain", className)} />
    </picture>
  );
}
