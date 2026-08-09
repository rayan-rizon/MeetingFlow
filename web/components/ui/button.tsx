import Link from "next/link";
import type { ComponentPropsWithoutRef, ElementType, ReactNode } from "react";
import { cn } from "@/lib/utils";

export type ButtonVariant =
  | "primary"
  | "secondary"
  | "ghost"
  | "outline"
  | "danger";
export type ButtonSize = "sm" | "md" | "lg";

const base =
  "relative inline-flex items-center justify-center gap-2 whitespace-nowrap rounded-full font-semibold transition-[transform,background-color,border-color,color,box-shadow] duration-200 ease-out-quint disabled:pointer-events-none disabled:opacity-50 active:scale-[0.98]";

const variants: Record<ButtonVariant, string> = {
  primary:
    "bg-brand-400 text-brand-fg shadow-[0_8px_28px_-10px_rgb(246_165_13/0.7)] hover:bg-brand-300 hover:shadow-[0_12px_36px_-10px_rgb(246_165_13/0.85)]",
  secondary:
    "bg-white text-surface-base hover:bg-white/85 shadow-[0_8px_24px_-12px_rgb(255_255_255/0.4)]",
  outline:
    "border border-hairline bg-white/[0.03] text-ink hover:border-hairline-strong hover:bg-white/[0.07]",
  ghost: "text-ink-secondary hover:bg-white/[0.06] hover:text-ink",
  danger:
    "border border-danger/25 bg-danger-dim text-danger hover:border-danger/45 hover:bg-danger/20",
};

const sizes: Record<ButtonSize, string> = {
  sm: "h-9 px-3.5 text-[13px]",
  md: "h-11 px-5 text-sm",
  lg: "h-12 px-6 text-[15px]",
};

export function buttonClass({
  variant = "primary",
  size = "md",
  className,
}: {
  variant?: ButtonVariant;
  size?: ButtonSize;
  className?: string;
} = {}) {
  return cn(base, variants[variant], sizes[size], className);
}

type ButtonProps = ComponentPropsWithoutRef<"button"> & {
  variant?: ButtonVariant;
  size?: ButtonSize;
};

export function Button({
  variant,
  size,
  className,
  children,
  ...props
}: ButtonProps) {
  return (
    <button className={buttonClass({ variant, size, className })} {...props}>
      {children}
    </button>
  );
}

type LinkButtonProps = ComponentPropsWithoutRef<typeof Link> & {
  variant?: ButtonVariant;
  size?: ButtonSize;
};

export function LinkButton({
  variant,
  size,
  className,
  children,
  ...props
}: LinkButtonProps) {
  return (
    <Link className={buttonClass({ variant, size, className })} {...props}>
      {children}
    </Link>
  );
}

/** Renders an <a> for external hrefs and a <Link> for internal ones. */
export function SmartButton({
  href,
  variant,
  size,
  className,
  children,
  ...rest
}: {
  href: string;
  variant?: ButtonVariant;
  size?: ButtonSize;
  className?: string;
  children: ReactNode;
} & Record<string, unknown>) {
  const external = /^https?:\/\//.test(href);
  const Tag = (external ? "a" : Link) as ElementType;

  return (
    <Tag
      href={href}
      {...(external ? { target: "_blank", rel: "noreferrer" } : {})}
      className={buttonClass({ variant, size, className })}
      {...rest}
    >
      {children}
    </Tag>
  );
}
