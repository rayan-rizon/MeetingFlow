"use client";

import { useEffect, useRef, useState, type RefObject } from "react";
import type { BorderBeam as BeamComponent, BorderBeamProps } from "border-beam";

function useNearViewport(ref: RefObject<HTMLElement | null>, contents = false) {
  const [ready, setReady] = useState(false);
  useEffect(() => {
    const root = ref.current;
    const target = contents ? root?.firstElementChild : root;
    if (!target) return;
    let cancelled = false;
    const observer = new IntersectionObserver((entries) => {
      if (!entries.some((entry) => entry.isIntersecting)) return;
      observer.disconnect();
      void document.fonts.ready.then(() => { if (!cancelled) setReady(true); });
    }, { rootMargin: "300px 0px" });
    observer.observe(target);
    return () => { cancelled = true; observer.disconnect(); };
  }, [ref, contents]);
  return ready;
}

// Keep authored content visible while the optional border effect loads.
// Offscreen cards do not initialize CSS/geometry observers during first paint.
export function BorderBeam(props: BorderBeamProps) {
  const root = useRef<HTMLDivElement>(null);
  const ready = useNearViewport(root, true);
  const [Beam, setBeam] = useState<typeof BeamComponent | null>(null);
  useEffect(() => {
    if (!ready) return;
    let cancelled = false;
    void import("border-beam").then(({ BorderBeam }) => {
      if (!cancelled) setBeam(() => BorderBeam);
    }, () => {});
    return () => { cancelled = true; };
  }, [ready]);
  return <div ref={root} className="contents">
    {Beam ? <Beam {...props} /> : <div className={props.className} style={props.style}>{props.children}</div>}
  </div>;
}
