/**
 * Platform marks. lucide-react covers the product's UI iconography but has no
 * vendor logos, so these live here as the single definition — previously the
 * Apple mark was re-declared inline in several landing components.
 */

type IconProps = {
  className?: string;
  size?: number;
};

export function AppleIcon({ className, size = 18 }: IconProps) {
  return (
    <svg
      viewBox="0 0 24 24"
      width={size}
      height={size}
      fill="currentColor"
      className={className}
      aria-hidden="true"
      focusable="false"
    >
      <path d="M14.8 3.2c1-1.2 1.2-2.7 1-3.2-1 0-2.2.7-2.9 1.5-.9 1.2-1.1 2.6-.9 3 .6.2 2-.3 2.8-1.3ZM9.2 20c1.2 0 1.6-.8 3.2-.8 1.5 0 1.8.8 3.1.8s2.3-1.2 3-2.5c1-1.4 1.3-2.8 1.4-2.8 0 0-2.6-1.2-2.6-4.1 0-2.5 2-3.7 2.1-3.8a4.5 4.5 0 0 0-3.9-2c-1.4 0-2.6.8-3.4.8-.8 0-1.9-.8-3.2-.8-2.3 0-4.8 2-4.8 6 0 2.3 1 4.8 2 6.5 1 1.5 1.9 2.7 3 2.7Z" />
    </svg>
  );
}

export function WindowsIcon({ className, size = 18 }: IconProps) {
  return (
    <svg
      viewBox="0 0 24 24"
      width={size}
      height={size}
      fill="currentColor"
      className={className}
      aria-hidden="true"
      focusable="false"
    >
      <path d="M3 5.5 10.2 4.5V11.4H3V5.5Zm8.4-1.2L21 3v8.4h-9.6V4.3ZM3 12.6h7.2v6.9L3 18.5v-5.9Zm8.4 0H21V21l-9.6-1.3v-7.1Z" />
    </svg>
  );
}
