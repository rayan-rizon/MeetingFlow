"use client";

import { useSyncExternalStore } from "react";
import { Monitor, Moon, Sun } from "lucide-react";
import { useTheme } from "@/components/theme-provider";
import { cn } from "@/lib/utils";

interface ThemeToggleProps {
  className?: string;
  variant?: "icon" | "pill";
}

export function ThemeToggle({ className, variant = "icon" }: ThemeToggleProps) {
  const { theme, preference, toggleTheme } = useTheme();
  // false during SSR/hydration, true once mounted on the client.
  const mounted = useSyncExternalStore(
    () => () => {},
    () => true,
    () => false,
  );

  if (!mounted) {
    return (
      <div
        className={cn(
          variant === "pill"
            ? "h-8 w-24 rounded-full border border-white/10 bg-white/[0.04]"
            : "size-8 sm:size-8.5 rounded-full border border-white/10 bg-white/[0.04]",
          className,
        )}
        aria-hidden="true"
      />
    );
  }

  const isLight = theme === "light";

  const getLabel = () => {
    if (preference === "system") return "System";
    if (preference === "light") return "Light";
    return "Dark";
  };

  if (variant === "pill") {
    return (
      <button
        type="button"
        onClick={toggleTheme}
        aria-label={`Theme: ${getLabel()} (${theme}). Click to cycle through System, Light, and Dark.`}
        title={`Theme: ${getLabel()} (${theme}) — click to switch`}
        className={cn(
          "inline-flex h-8 items-center gap-2 rounded-full border px-3 text-xs font-semibold backdrop-blur-md transition-all duration-200 active:scale-95",
          isLight
            ? "border-black/[0.1] bg-white text-[#171717] shadow-xs hover:border-black/[0.16] hover:bg-[#FAF7F2]"
            : "border-white/10 bg-white/[0.05] text-white shadow-btn-3d-dark hover:border-white/15 hover:bg-white/[0.09]",
          className,
        )}
      >
        {preference === "system" ? (
          <>
            <Monitor className={cn("size-3.5", isLight ? "text-brand-600" : "text-brand-400")} />
            <span>System</span>
          </>
        ) : preference === "light" ? (
          <>
            <Sun className="size-3.5 text-amber-500" />
            <span>Light</span>
          </>
        ) : (
          <>
            <Moon className="size-3.5 text-brand-400" />
            <span>Dark</span>
          </>
        )}
      </button>
    );
  }

  return (
    <button
      type="button"
      onClick={toggleTheme}
      aria-label={`Theme: ${getLabel()} (${theme}) — click to switch`}
      title={`Theme: ${getLabel()} (${theme}) — click to switch`}
      className={cn(
        "flex size-8 sm:size-8.5 shrink-0 items-center justify-center rounded-full border backdrop-blur-md transition-all duration-200 hover:-translate-y-0.5 active:translate-y-0.5 active:scale-95",
        isLight
          ? "border-black/[0.1] bg-white text-[#171717] shadow-[0_1px_3px_rgba(0,0,0,0.05)] hover:border-brand-400/40 hover:bg-[#FFF7ED] hover:text-brand-500"
          : "border-white/10 bg-white/[0.05] text-ink shadow-btn-3d-dark hover:border-white/15 hover:bg-white/[0.09] hover:text-white",
        className,
      )}
    >
      {preference === "system" ? (
        <Monitor
          className={cn(
            "size-4 transition-transform duration-200",
            isLight ? "text-brand-600" : "text-brand-400",
          )}
        />
      ) : preference === "light" ? (
        <Sun className="size-4 text-amber-500 transition-transform duration-200" />
      ) : (
        <Moon className="size-4 text-brand-400 transition-transform duration-200" />
      )}
    </button>
  );
}
