"use client";

import { useEffect, useRef, useState } from "react";
import media from "@/lib/generated/site-media.json";

/** Silent native-app demonstration; phone viewers receive a smaller encode of the full composition. */
export function HeroProductVideo() {
  const [failed, setFailed] = useState(false);
  const videoRef = useRef<HTMLVideoElement>(null);
  const sourceRef = useRef("");
  const posterRef = useRef<HTMLImageElement>(null);

  useEffect(() => {
    const video = videoRef.current;
    if (!video) return;
    const mobile = window.matchMedia("(max-width: 639px)");
    const reduced = window.matchMedia("(prefers-reduced-motion: reduce)");
    const connection = (navigator as Navigator & {
      connection?: EventTarget & { saveData?: boolean };
    }).connection;
    let visible = false;
    let posterReady = false;
    const poster = posterRef.current;
    const onPosterLoad = () => {
      if (!poster || !video) return;
      video.poster = poster.currentSrc;
      posterReady = true;
      syncPlayback();
    };
    poster?.addEventListener("load", onPosterLoad);
    if (poster?.complete && poster.naturalWidth) onPosterLoad();

    function selectSource() {
      if (!video) return;
      video.pause();
      // Leave only the poster loaded until the hero reaches the viewport.
      sourceRef.current = mobile.matches
        ? media.hero.mobile
        : media.hero.desktop;
      if (video.hasAttribute("src")) {
        video.removeAttribute("src");
        video.load();
      }
      syncPlayback();
    }

    function syncPlayback() {
      if (!video) return;
      if (posterReady && visible && !document.hidden && !reduced.matches && !connection?.saveData) {
        if (video.getAttribute("src") !== sourceRef.current) video.src = sourceRef.current;
        void video.play().catch(() => { /* Keep the poster if autoplay is blocked. */ });
      } else {
        video.pause();
      }
    }
    selectSource();
    const observer = new IntersectionObserver(([entry]) => {
      // A partially visible phone preview stays on its poster until scrolled
      // into view, keeping the clip out of the initial mobile request queue.
      visible = entry.isIntersecting && (!mobile.matches || entry.intersectionRatio >= 0.95);
      syncPlayback();
    }, { threshold: [0.1, 0.95] });
    observer.observe(video);
    mobile.addEventListener("change", selectSource);
    reduced.addEventListener("change", syncPlayback);
    connection?.addEventListener("change", syncPlayback);
    document.addEventListener("visibilitychange", syncPlayback);
    return () => {
      observer.disconnect();
      poster?.removeEventListener("load", onPosterLoad);
      mobile.removeEventListener("change", selectSource);
      reduced.removeEventListener("change", syncPlayback);
      connection?.removeEventListener("change", syncPlayback);
      document.removeEventListener("visibilitychange", syncPlayback);
      video.pause();
    };
  }, []);

  return (
    <figure data-hero-preview className="relative mx-auto mt-10 w-full max-w-[1100px] sm:mt-14">
      <div className="relative overflow-hidden rounded-2xl bg-[#09090b] sm:rounded-3xl [html[data-theme=light]_&]:ring-1 [html[data-theme=light]_&]:ring-black/[0.08] [html[data-theme=light]_&]:shadow-[0_24px_80px_-20px_rgba(255,85,0,0.18),0_12px_36px_-10px_rgba(0,0,0,0.08)]">
        <picture>
          <source media="(max-width: 639px)" srcSet={media.hero.posterMobile} />
          {/* Native picture selects the correct poster before hydration. */}
          <img ref={posterRef} src={media.hero.poster} width={1440} height={900}
            alt="" fetchPriority="high" loading="eager" decoding="async"
            className="block aspect-[8/5] h-auto w-full object-contain" />
        </picture>
        <video
          ref={videoRef}
          hidden={failed}
          style={failed ? { display: "none" } : undefined}
          onError={() => setFailed(true)}
          width={1440}
          height={900}
          autoPlay
          muted
          loop
          playsInline
          preload="none"
          aria-label="Meeting Flow app demonstration: start a meeting, read live transcripts and private AI answers, then see the screen-share view."
          aria-describedby="hero-video-description"
          className="absolute inset-0 block h-full w-full object-contain"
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
