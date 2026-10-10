"use client";

import { useEffect, useRef, useState } from "react";
import { Pause, Play } from "lucide-react";

/** Silent native-app demonstration; phone viewers receive a separate composition. */
export function HeroProductVideo() {
  const videoRef = useRef<HTMLVideoElement>(null);
  const sourceRef = useRef("");
  const [playing, setPlaying] = useState(false);
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    const video = videoRef.current;
    if (!video) return;
    const mobile = window.matchMedia("(max-width: 639px)");
    const reduced = window.matchMedia("(prefers-reduced-motion: reduce)");
    const connection = (navigator as Navigator & {
      connection?: EventTarget & { saveData?: boolean };
    }).connection;
    let visible = false;
    let userPaused = false;

    function selectSource() {
      if (!video) return;
      video.pause();
      video.poster = mobile.matches
        ? "/videos/meeting-flow-hero-mobile.webp"
        : "/videos/meeting-flow-hero.webp";
      // Leave only the poster loaded until the hero reaches the viewport.
      sourceRef.current = mobile.matches
        ? "/videos/meeting-flow-hero-mobile.mp4"
        : "/videos/meeting-flow-hero.mp4";
      if (video.hasAttribute("src")) {
        video.removeAttribute("src");
        video.load();
      }
      syncPlayback();
    }

    function syncPlayback() {
      if (!video) return;
      if (visible && !document.hidden && !reduced.matches && !connection?.saveData && !userPaused) {
        if (video.getAttribute("src") !== sourceRef.current) video.src = sourceRef.current;
        void video.play().catch(() => setPlaying(false));
      } else {
        video.pause();
      }
    }
    function trackUserPause(event: Event) {
      userPaused = (event as CustomEvent<boolean>).detail;
    }
    selectSource();
    const observer = new IntersectionObserver(([entry]) => {
      visible = entry.isIntersecting;
      syncPlayback();
    }, { threshold: 0.1 });
    observer.observe(video);
    mobile.addEventListener("change", selectSource);
    reduced.addEventListener("change", syncPlayback);
    connection?.addEventListener("change", syncPlayback);
    document.addEventListener("visibilitychange", syncPlayback);
    video.addEventListener("hero-user-pause", trackUserPause);
    return () => {
      observer.disconnect();
      mobile.removeEventListener("change", selectSource);
      reduced.removeEventListener("change", syncPlayback);
      connection?.removeEventListener("change", syncPlayback);
      document.removeEventListener("visibilitychange", syncPlayback);
      video.removeEventListener("hero-user-pause", trackUserPause);
      video.pause();
    };
  }, []);

  async function togglePlayback() {
    const video = videoRef.current;
    if (!video) return;
    if (video.paused) {
      if (video.getAttribute("src") !== sourceRef.current) video.src = sourceRef.current;
      video.dispatchEvent(new CustomEvent("hero-user-pause", { detail: false }));
      try { await video.play(); } catch { setPlaying(false); }
    } else {
      video.dispatchEvent(new CustomEvent("hero-user-pause", { detail: true }));
      video.pause();
    }
  }

  return (
    <figure data-hero-preview className="relative mx-auto mt-10 w-full max-w-[1100px] sm:mt-14">
      <div className="relative overflow-hidden rounded-2xl border border-white/10 bg-[#09090b] shadow-[0_24px_80px_rgba(0,0,0,0.45)] sm:rounded-3xl">
        <video
          ref={videoRef}
          width={1440}
          height={900}
          muted
          loop
          playsInline
          preload="none"
          poster="/videos/meeting-flow-hero.webp"
          aria-label="Meeting Flow app demonstration: start a meeting, read live transcripts and private AI answers, then see the screen-share view."
          aria-describedby="hero-video-description"
          className="block aspect-[720/1000] h-auto w-full object-contain sm:aspect-[8/5]"
          onPlay={() => { setPlaying(true); setFailed(false); }}
          onPause={() => setPlaying(false)}
          onError={() => { setFailed(true); setPlaying(false); }}
        />
      </div>
      <div className="mt-3 flex items-center justify-between gap-3 px-1">
        <span className="text-xs text-ink-secondary">See Meeting Flow in action</span>
        {!failed && (
          <button
            type="button"
            onClick={() => void togglePlayback()}
            aria-label={playing ? "Pause app demonstration" : "Play app demonstration"}
            className="inline-flex min-h-11 items-center gap-2 rounded-full border border-white/15 bg-black/80 px-4 text-xs font-medium text-white backdrop-blur-sm transition-colors hover:bg-black focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-brand-400"
          >
            {playing ? <Pause size={14} /> : <Play size={14} />}
            {playing ? "Pause" : "Play demo"}
          </button>
        )}
      </div>
      <figcaption id="hero-video-description" className="sr-only">
        Animated demonstration of the native Meeting Flow app with sample content.
        The toolbar starts a meeting. Live conversation appears beside a streaming
        AI answer. The assistant disappears from the shared-screen view.
      </figcaption>
    </figure>
  );
}
