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
  "relative inline-flex items-center justify-center gap-2 whitespace-nowrap rounded-full font-semibold transition-[transform,background-color,border-color,box-shadow,opacity,color] duration-150 ease-out disabled:pointer-events-none disabled:opacity-50 hover:-translate-y-0.5 active:translate-y-0.5 active:scale-[0.98]";

const variants: Record<ButtonVariant, string> = {
  primary:
    "bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] text-brand-fg shadow-btn-3d hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover active:shadow-btn-3d-active",
  secondary:
    "bg-gradient-to-b from-white via-zinc-100 to-zinc-200 text-surface-base shadow-btn-3d-secondary hover:from-white hover:to-zinc-100 hover:shadow-btn-3d-secondary-hover active:shadow-btn-3d-secondary-active",
  outline:
    "border border-white/10 bg-gradient-to-b from-white/[0.08] to-white/[0.02] text-ink shadow-btn-3d-dark hover:border-white/15 hover:from-white/[0.12] hover:to-white/[0.04] hover:shadow-btn-3d-dark-hover active:shadow-btn-3d-dark-active",
  ghost: "text-ink-secondary hover:bg-white/[0.06] hover:text-ink active:translate-y-0",
  danger:
    "border border-danger/30 bg-gradient-to-b from-danger-dim to-danger-dim/60 text-danger shadow-[inset_0_1px_0_0_rgba(255,255,255,0.15),0_2px_0_0_rgba(248,113,113,0.35),0_3px_8px_-1px_rgba(0,0,0,0.5)] hover:border-danger/50 hover:bg-danger/20",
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
