"use client";

import { useEffect, useRef, useState } from "react";
import { cn } from "@/lib/utils";

/**
 * A silent product clip rendered from the real app UI (videos/site-clips).
 * Only the poster loads until the clip is on screen and allowed to play;
 * phones get the 960px encode. With reduced motion or Save-Data the poster
 * (the clip's finished frame) is all that's shown.
 */
export function SiteClip({ name, play = true, loop = false, label, className, onEnded, onTimeUpdate, onCanAnimate }: {
  name: string;
  /** Whether this clip should be playing (e.g. it is the active chapter). */
  play?: boolean;
  loop?: boolean;
  label: string;
  className?: string;
  onEnded?: () => void;
  onTimeUpdate?: (progress: number) => void;
  onCanAnimate?: (canAnimate: boolean) => void;
}) {
  const ref = useRef<HTMLVideoElement>(null);
  const [visible, setVisible] = useState(false);
  const [canAnimate, setCanAnimate] = useState(false);
  const [pageVisible, setPageVisible] = useState(true);

  useEffect(() => {
    const sync = () => setPageVisible(!document.hidden);
    sync();
    document.addEventListener("visibilitychange", sync);
    return () => document.removeEventListener("visibilitychange", sync);
  }, []);

  useEffect(() => {
    const reduced = window.matchMedia("(prefers-reduced-motion: reduce)");
    const saveData = (navigator as Navigator & { connection?: { saveData?: boolean } }).connection?.saveData;
    const sync = () => {
      const ok = !reduced.matches && !saveData;
      setCanAnimate(ok);
      onCanAnimate?.(ok);
    };
    sync();
    reduced.addEventListener("change", sync);
    return () => reduced.removeEventListener("change", sync);
  }, [onCanAnimate]);

  useEffect(() => {
    const video = ref.current;
    if (!video) return;
    const observer = new IntersectionObserver(([entry]) => setVisible(entry.isIntersecting), { threshold: 0.25 });
    observer.observe(video);
    return () => observer.disconnect();
  }, []);

  useEffect(() => {
    const video = ref.current;
    if (!video) return;
    const shouldPlay = play && visible && canAnimate && pageVisible;
    if (shouldPlay) {
      if (!video.getAttribute("src")) {
        const mobile = window.matchMedia("(max-width: 639px)").matches;
        video.src = `/videos/site/${name}${mobile ? "-mobile" : ""}.mp4`;
      }
      void video.play().catch(() => { /* Autoplay blocked: the poster stays. */ });
    } else {
      video.pause();
    }
  }, [play, visible, canAnimate, pageVisible, name]);

  // Restart from the top whenever this clip becomes the one to play.
  useEffect(() => {
    const video = ref.current;
    if (video && play && video.getAttribute("src")) video.currentTime = 0;
  }, [play]);

  return (
    <video
      ref={ref}
      aria-label={label}
      poster={`/videos/site/${name}.webp`}
      muted
      playsInline
      loop={loop}
      preload="none"
      onEnded={onEnded}
      onTimeUpdate={(e) => {
        const v = e.currentTarget;
        if (v.duration) onTimeUpdate?.(v.currentTime / v.duration);
      }}
      className={cn("block h-full w-full object-cover", className)}
    />
  );
}
