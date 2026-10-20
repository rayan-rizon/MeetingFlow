"use client";

import { useEffect, useId, useRef, useState } from "react";
import Link from "next/link";
import { Copy, MoreHorizontal, Pencil, Trash2 } from "lucide-react";

const ITEM = "flex w-full items-center gap-2.5 rounded-lg px-2.5 py-2 text-xs font-medium outline-none transition-colors duration-150 focus-visible:bg-white/[0.06]";

/**
 * The ⋯ menu on a profile card. Controlled (not a <details>) so a press
 * anywhere outside, Escape, or picking an item closes it.
 */
export function ProfileCardMenu({
  profileId,
  name,
  deleteDisabled,
  onDelete,
}: {
  profileId: string;
  name: string;
  deleteDisabled: boolean;
  onDelete: () => void;
}) {
  const [open, setOpen] = useState(false);
  const rootRef = useRef<HTMLDivElement>(null);
  const triggerRef = useRef<HTMLButtonElement>(null);
  const menuId = useId();

  useEffect(() => {
    if (!open) return;
    const onPointerDown = (event: PointerEvent) => {
      if (!rootRef.current?.contains(event.target as Node)) setOpen(false);
    };
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key !== "Escape") return;
      setOpen(false);
      triggerRef.current?.focus();
    };
    document.addEventListener("pointerdown", onPointerDown);
    document.addEventListener("keydown", onKeyDown);
    return () => {
      document.removeEventListener("pointerdown", onPointerDown);
      document.removeEventListener("keydown", onKeyDown);
    };
  }, [open]);

  return (
    <div ref={rootRef} className="relative z-10 shrink-0">
      <button
        ref={triggerRef}
        type="button"
        aria-label={`Actions for ${name}`}
        aria-haspopup="menu"
        aria-expanded={open}
        aria-controls={open ? menuId : undefined}
        onClick={() => setOpen((value) => !value)}
        className="flex size-8 items-center justify-center rounded-lg text-ink-tertiary transition-[background-color,color,transform] duration-150 ease-out hover:bg-white/[0.07] hover:text-ink focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-400 active:scale-95 aria-expanded:bg-white/[0.07] aria-expanded:text-ink"
      >
        <MoreHorizontal className="size-4" aria-hidden="true" />
      </button>
      {open ? (
        <div
          id={menuId}
          role="menu"
          className="absolute right-0 top-9 z-20 w-44 origin-top-right rounded-xl border border-white/[0.07] bg-surface-overlay p-1.5 shadow-panel transition-[opacity,transform] duration-150 ease-[cubic-bezier(0.23,1,0.32,1)] starting:scale-95 starting:opacity-0 motion-reduce:transition-none"
        >
          <Link role="menuitem" href={`/dashboard/profiles/${profileId}`} onClick={() => setOpen(false)} className={`${ITEM} text-ink-secondary hover:bg-white/[0.06] hover:text-ink`}>
            <Pencil className="size-3.5" aria-hidden="true" /> Edit profile
          </Link>
          <Link role="menuitem" href={`/dashboard/profiles/new?duplicate=${profileId}`} onClick={() => setOpen(false)} className={`${ITEM} text-ink-secondary hover:bg-white/[0.06] hover:text-ink`}>
            <Copy className="size-3.5" aria-hidden="true" /> Duplicate profile
          </Link>
          <button
            type="button"
            role="menuitem"
            disabled={deleteDisabled}
            onClick={() => { setOpen(false); onDelete(); }}
            className={`${ITEM} text-danger hover:bg-danger/[0.08] focus-visible:bg-danger/[0.08] disabled:opacity-50`}
          >
            <Trash2 className="size-3.5" aria-hidden="true" /> Delete profile
          </button>
        </div>
      ) : null}
    </div>
  );
}
