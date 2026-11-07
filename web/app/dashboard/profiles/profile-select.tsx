"use client";

import { Children, isValidElement, useEffect, useId, useLayoutEffect, useRef, useState, type KeyboardEvent, type ReactNode } from "react";
import { createPortal } from "react-dom";
import { Check, ChevronDown } from "lucide-react";
import { cn } from "@/lib/utils";

type ProfileSelectProps = {
  children: ReactNode;
  className?: string;
  value: string;
  onValueChange: (value: string) => void;
  disabled?: boolean;
  "aria-label": string;
  "aria-labelledby"?: string;
};

export function ProfileSelect({ children, className, ...props }: ProfileSelectProps) {
  const id = useId();
  const trigger = useRef<HTMLButtonElement>(null);
  const menu = useRef<HTMLDivElement>(null);
  const search = useRef({ text: "", time: 0 });
  const revealActive = useRef(false);
  const [open, setOpen] = useState(false);
  const [active, setActive] = useState(0);
  const upward = useRef(false);
  const options = Children.toArray(children).flatMap((child) => {
    if (!isValidElement<{ value?: string; children?: ReactNode; disabled?: boolean }>(child) || child.type !== "option") return [];
    const label = Children.toArray(child.props.children).join("");
    return [{ value: String(child.props.value ?? label), label, disabled: Boolean(child.props.disabled) }];
  });
  const selected = Math.max(0, options.findIndex((option) => option.value === props.value));

  function close(restoreFocus = false) {
    setOpen(false);
    if (restoreFocus) trigger.current?.focus();
  }

  // Positioned imperatively so it can track the trigger on every scroll event
  // without a React render (a render per scroll tick lags a frame and jitters).
  function place() {
    const node = menu.current;
    if (!node || !trigger.current) return;
    const rect = trigger.current.getBoundingClientRect();
    if (rect.bottom < 0 || rect.top > window.innerHeight) { setOpen(false); return; }
    const space = upward.current ? rect.top - 16 : window.innerHeight - rect.bottom - 16;
    const width = Math.min(rect.width, window.innerWidth - 24);
    const { style } = node;
    style.position = "fixed";
    style.width = `${width}px`;
    style.left = `${Math.max(12, Math.min(rect.left, window.innerWidth - width - 12))}px`;
    style.maxHeight = `${Math.max(96, Math.min(280, space))}px`;
    style.top = upward.current ? "" : `${rect.bottom + 6}px`;
    style.bottom = upward.current ? `${window.innerHeight - rect.top + 6}px` : "";
  }

  function show() {
    if (!trigger.current || trigger.current.matches(":disabled")) return;
    const rect = trigger.current.getBoundingClientRect();
    const below = window.innerHeight - rect.bottom - 16;
    upward.current = below < 200 && rect.top - 16 > below;
    revealActive.current = true;
    setActive(selected);
    setOpen(true);
  }

  function choose(index: number) {
    const option = options[index];
    if (!option || option.disabled || trigger.current?.matches(":disabled")) return;
    props.onValueChange(option.value);
    close(true);
  }

  function onKeyDown(event: KeyboardEvent<HTMLButtonElement>) {
    if (event.key === "Tab") { close(); return; }
    if (event.key === "Escape") { event.preventDefault(); close(true); return; }
    if (["ArrowDown", "ArrowUp", "Home", "End", "Enter", " "].includes(event.key)) {
      event.preventDefault();
      if (!open) { show(); return; }
      if (event.key === "Enter" || event.key === " ") { choose(active); return; }
      const enabled = options.map((option, index) => option.disabled ? -1 : index).filter((index) => index >= 0);
      if (!enabled.length) return;
      const current = Math.max(0, enabled.indexOf(active));
      const next = event.key === "Home" ? 0 : event.key === "End" ? enabled.length - 1 : (current + (event.key === "ArrowDown" ? 1 : -1) + enabled.length) % enabled.length;
      revealActive.current = true;
      setActive(enabled[next]);
      return;
    }
    if (event.key.length === 1 && !event.ctrlKey && !event.metaKey && !event.altKey) {
      event.preventDefault();
      const now = Date.now();
      const text = (now - search.current.time < 700 ? search.current.text : "") + event.key.toLowerCase();
      search.current = { text, time: now };
      const found = options.findIndex((option) => !option.disabled && option.label.toLowerCase().startsWith(text));
      if (!open) show();
      if (found >= 0) { revealActive.current = true; setActive(found); }
    }
  }

  useEffect(() => {
    if (!open) return;
    const outside = (event: PointerEvent) => {
      if (!menu.current?.contains(event.target as Node) && !trigger.current?.contains(event.target as Node)) setOpen(false);
    };
    const dismiss = () => setOpen(false);
    const scroll = (event: Event) => { if (!menu.current?.contains(event.target as Node)) place(); };
    document.addEventListener("pointerdown", outside);
    document.addEventListener("visibilitychange", dismiss);
    window.addEventListener("resize", place);
    window.addEventListener("scroll", scroll, true);
    return () => {
      document.removeEventListener("pointerdown", outside);
      document.removeEventListener("visibilitychange", dismiss);
      window.removeEventListener("resize", place);
      window.removeEventListener("scroll", scroll, true);
    };
  }, [open]);

  useLayoutEffect(() => { if (open) place(); }, [open]);

  useEffect(() => {
    if (open && revealActive.current) {
      menu.current?.querySelector(`[data-index="${active}"]`)?.scrollIntoView({ block: "nearest" });
      revealActive.current = false;
    }
  }, [active, open]);

  return (
    <div className="relative">
      <button ref={trigger} type="button" role="combobox" aria-label={props["aria-label"]} aria-labelledby={props["aria-labelledby"]} aria-expanded={open} aria-controls={open ? id : undefined} aria-activedescendant={open ? `${id}-${active}` : undefined} aria-haspopup="listbox" disabled={props.disabled} onClick={() => open ? close() : show()} onKeyDown={onKeyDown} className={cn(className, "relative flex w-full items-center text-left pr-10", open && "border-brand-400/60 bg-white/[0.05] [html[data-theme=light]_&]:border-brand-500 [html[data-theme=light]_&]:bg-white")}>
        <span className="truncate">{options[selected]?.label}</span>
        <ChevronDown aria-hidden="true" strokeWidth={1.5} className={cn("pointer-events-none absolute right-3.5 top-1/2 size-4 -translate-y-1/2 text-ink-secondary transition-transform duration-150 motion-reduce:transition-none", open && "rotate-180")} />
      </button>
      {open && createPortal(
        <div ref={menu} id={id} data-lenis-prevent role="listbox" aria-label={props["aria-label"]} className="fixed z-[100] overflow-y-auto overscroll-contain touch-pan-y rounded-xl border border-white/10 bg-[#202020] p-1.5 text-sm text-ink shadow-[0_12px_32px_rgba(0,0,0,.4)] [color-scheme:dark] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:border-black/[0.1] [html[data-theme=light]_&]:shadow-panel [html[data-theme=light]_&]:[color-scheme:light]">
          {options.map((option, index) => (
            <div key={`${option.value}-${index}`} id={`${id}-${index}`} role="option" aria-selected={index === selected} aria-disabled={option.disabled || undefined} data-index={index} onPointerMove={() => { revealActive.current = false; if (!option.disabled) setActive(index); }} onPointerDown={(event) => { if (event.pointerType === "mouse") event.preventDefault(); }} onClick={() => choose(index)} className={cn("flex min-h-9 cursor-pointer items-center gap-2 rounded-lg px-2.5 py-2 text-xs", index === active && "bg-white/[0.07] [html[data-theme=light]_&]:bg-black/[0.05]", index === selected ? "font-medium text-brand-300 [html[data-theme=light]_&]:text-brand-600" : "text-ink-secondary", option.disabled && "cursor-not-allowed opacity-40")}>
              <span className="min-w-0 flex-1">{option.label}</span>
              {index === selected && <Check aria-hidden="true" className="size-3.5 shrink-0" />}
            </div>
          ))}
        </div>, document.body,
      )}
    </div>
  );
}
