"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { ChevronDown } from "lucide-react";
import { cn } from "@/lib/utils";

export type TocItem = { id: string; label: string };

/** Distance from the top of the viewport at which a heading counts as "reached". */
const REACH_LINE = 150;

/**
 * The section the reader is in: the last heading that has scrolled past the
 * reach line, or the last one when the page is at its end (a short final
 * section can never reach the line on its own).
 */
function useActiveSection(items: TocItem[]): string {
  const [active, setActive] = useState(items[0]?.id ?? "");

  useEffect(() => {
    const headings = items
      .map((item) => document.getElementById(item.id))
      .filter((el): el is HTMLElement => el !== null);
    if (!headings.length) return;

    let frame = 0;
    const update = () => {
      frame = 0;
      let current = headings[0].id;
      for (const heading of headings) {
        if (heading.getBoundingClientRect().top <= REACH_LINE) current = heading.id;
        else break;
      }
      const atEnd = window.innerHeight + window.scrollY >= document.documentElement.scrollHeight - 4;
      if (atEnd) current = headings[headings.length - 1].id;
      setActive(current);
    };
    const onScroll = () => {
      if (!frame) frame = requestAnimationFrame(update);
    };

    update();
    window.addEventListener("scroll", onScroll, { passive: true });
    window.addEventListener("resize", onScroll);
    window.addEventListener("hashchange", onScroll);
    return () => {
      if (frame) cancelAnimationFrame(frame);
      window.removeEventListener("scroll", onScroll);
      window.removeEventListener("resize", onScroll);
      window.removeEventListener("hashchange", onScroll);
    };
  }, [items]);

  return active;
}

/** Desktop: a sticky rail beside the article. The active section carries an orange mark. */
export function DocTocRail({ items }: { items: TocItem[] }) {
  const active = useActiveSection(items);
  const listRef = useRef<HTMLUListElement>(null);
  const index = Math.max(0, items.findIndex((item) => item.id === active));

  // Keep the active entry visible when the list is taller than the viewport.
  useEffect(() => {
    listRef.current
      ?.querySelector<HTMLElement>("[aria-current='location']")
      ?.scrollIntoView({ block: "nearest" });
  }, [active]);

  return (
    <nav aria-label="On this page" className="hidden lg:sticky lg:top-28 lg:block">
      <div className="mb-4 flex items-baseline justify-between gap-3">
        <p className="mf-eyebrow">On this page</p>
        <p className="font-mono text-[11px] text-ink-tertiary tabular-nums" aria-hidden="true">
          {index + 1}/{items.length}
        </p>
      </div>
      <ul
        ref={listRef}
        className="max-h-[calc(100vh-11rem)] overflow-y-auto border-l border-white/[0.08] [scrollbar-width:none] [&::-webkit-scrollbar]:hidden"
      >
        {items.map((item) => {
          const current = item.id === active;
          return (
            <li key={item.id}>
              <a
                href={`#${item.id}`}
                aria-current={current ? "location" : undefined}
                className={cn(
                  "relative block py-[7px] pr-2 pl-4 text-[13px] leading-snug transition-colors duration-150 ease-out",
                  "before:absolute before:top-0 before:bottom-0 before:-left-px before:w-0.5 before:origin-center before:scale-y-0 before:rounded-full before:bg-brand-400 before:transition-transform before:duration-200 before:ease-out before:content-['']",
                  current
                    ? "font-semibold text-white before:scale-y-100"
                    : "text-ink-tertiary [@media(hover:hover)]:hover:text-ink-secondary",
                )}
              >
                {item.label}
              </a>
            </li>
          );
        })}
      </ul>
    </nav>
  );
}

/** Phones and tablets: a sticky bar that names the current section and opens the full list. */
export function DocTocBar({ items }: { items: TocItem[] }) {
  const active = useActiveSection(items);
  const [open, setOpen] = useState(false);
  const rootRef = useRef<HTMLDivElement>(null);
  const current = items.find((item) => item.id === active) ?? items[0];

  const close = useCallback(() => setOpen(false), []);

  useEffect(() => {
    if (!open) return;
    const onPointerDown = (event: PointerEvent) => {
      if (!rootRef.current?.contains(event.target as Node)) close();
    };
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === "Escape") close();
    };
    document.addEventListener("pointerdown", onPointerDown);
    document.addEventListener("keydown", onKeyDown);
    return () => {
      document.removeEventListener("pointerdown", onPointerDown);
      document.removeEventListener("keydown", onKeyDown);
    };
  }, [open, close]);

  return (
    <div ref={rootRef} className="sticky top-[76px] z-20 mb-8 lg:hidden">
      <button
        type="button"
        aria-expanded={open}
        aria-controls="doc-toc-list"
        onClick={() => setOpen((value) => !value)}
        className="flex min-h-12 w-full items-center justify-between gap-3 rounded-2xl border border-white/[0.1] bg-[#0b0b0f]/90 px-4 text-left shadow-[0_12px_40px_-16px_rgba(0,0,0,0.8)] backdrop-blur-xl transition-[border-color,transform] duration-150 ease-out active:scale-[0.99]"
      >
        <span className="min-w-0">
          <span className="block text-[11.5px] text-ink-tertiary">On this page</span>
          <span className="block truncate text-[14px] font-semibold text-white">{current?.label}</span>
        </span>
        <ChevronDown
          className={cn("size-4 shrink-0 text-ink-secondary transition-transform duration-200 ease-out", open && "rotate-180")}
          aria-hidden="true"
        />
      </button>
      {open ? (
        <ul
          id="doc-toc-list"
          className="absolute inset-x-0 top-[calc(100%+8px)] max-h-[60vh] overflow-y-auto rounded-2xl border border-white/[0.1] bg-[#0b0b0f]/95 p-2 shadow-[0_24px_60px_-16px_rgba(0,0,0,0.9)] backdrop-blur-xl"
        >
          {items.map((item) => (
            <li key={item.id}>
              <a
                href={`#${item.id}`}
                onClick={close}
                aria-current={item.id === active ? "location" : undefined}
                className={cn(
                  "flex min-h-11 items-center rounded-xl px-3 text-[14px] transition-colors duration-150",
                  item.id === active ? "bg-brand-400/10 font-semibold text-white" : "text-ink-secondary active:bg-white/[0.05]",
                )}
              >
                {item.label}
              </a>
            </li>
          ))}
        </ul>
      ) : null}
    </div>
  );
}
