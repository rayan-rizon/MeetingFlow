"use client";

import { useEffect, useRef } from "react";

/** Silent native-app demonstration; phone viewers receive a separate composition. */
export function HeroProductVideo() {
  const videoRef = useRef<HTMLVideoElement>(null);
  const sourceRef = useRef("");

  useEffect(() => {
    const video = videoRef.current;
    if (!video) return;
    const mobile = window.matchMedia("(max-width: 639px)");
    const reduced = window.matchMedia("(prefers-reduced-motion: reduce)");
    const connection = (navigator as Navigator & {
      connection?: EventTarget & { saveData?: boolean };
    }).connection;
    let visible = false;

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
      if (visible && !document.hidden && !reduced.matches && !connection?.saveData) {
        if (video.getAttribute("src") !== sourceRef.current) video.src = sourceRef.current;
        void video.play().catch(() => { /* Keep the poster if autoplay is blocked. */ });
      } else {
        video.pause();
      }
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
    return () => {
      observer.disconnect();
      mobile.removeEventListener("change", selectSource);
      reduced.removeEventListener("change", syncPlayback);
      connection?.removeEventListener("change", syncPlayback);
      document.removeEventListener("visibilitychange", syncPlayback);
      video.pause();
    };
  }, []);

  return (
    <figure data-hero-preview className="relative mx-auto mt-10 w-full max-w-[1100px] sm:mt-14">
      <div className="relative overflow-hidden rounded-2xl border border-white/10 bg-[#09090b] shadow-[0_24px_80px_rgba(0,0,0,0.45)] sm:rounded-3xl">
        <video
          ref={videoRef}
          width={1440}
          height={900}
          autoPlay
          muted
          loop
          playsInline
          preload="none"
          poster="/videos/meeting-flow-hero.webp"
          aria-label="Meeting Flow app demonstration: start a meeting, read live transcripts and private AI answers, then see the screen-share view."
          aria-describedby="hero-video-description"
          className="block aspect-[720/1000] h-auto w-full object-contain sm:aspect-[8/5]"
        />
      </div>
      <figcaption id="hero-video-description" className="sr-only">
        Animated demonstration of the native Meeting Flow app with sample content.
        The toolbar starts a meeting. Live conversation appears beside a streaming
        AI answer. The assistant disappears from the shared-screen view.
      </figcaption>
    </figure>
  );
}
