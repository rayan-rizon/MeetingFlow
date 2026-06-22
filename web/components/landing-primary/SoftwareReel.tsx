"use client";

import { Player } from "@remotion/player";
import {
  AbsoluteFill,
  Easing,
  interpolate,
  useCurrentFrame,
  useVideoConfig,
} from "remotion";
import { AudioLines, Bot, CreditCard, Mic2, MonitorDown, Sparkles } from "lucide-react";

const scenes = [
  {
    label: "Live capture",
    title: "Audio is captured locally",
    body: "Meeting Flow separates speaker turns and keeps the current question in view.",
    icon: Mic2,
    accent: "#fed104",
  },
  {
    label: "AI response",
    title: "Suggested answer lands fast",
    body: "The response panel uses your profile, role, resume, and recent meeting context.",
    icon: Sparkles,
    accent: "#38bdf8",
  },
  {
    label: "Account control",
    title: "Plans, credits, and downloads stay clear",
    body: "Users manage billing, sessions, and desktop downloads from the web dashboard.",
    icon: CreditCard,
    accent: "#34d399",
  },
];

const transcript = [
  "Can you explain your system design tradeoff?",
  "Mention scale, failure modes, and user impact.",
  "Tie the answer back to the team's priorities.",
];

function clamp(frame: number, input: [number, number], output: [number, number]) {
  return interpolate(frame, input, output, {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
    easing: Easing.bezier(0.16, 1, 0.3, 1),
  });
}

function MeetingFlowReel() {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();
  const sceneLength = fps * 2.2;
  const sceneIndex = Math.min(scenes.length - 1, Math.floor(frame / sceneLength));
  const scene = scenes[sceneIndex];
  const localFrame = frame - sceneIndex * sceneLength;
  const enter = Math.max(0.96, clamp(localFrame, [0, fps * 0.55], [0, 1]));
  const scan = interpolate(frame % (fps * 3), [0, fps * 3], [0, 100], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
  });
  const Icon = scene.icon;

  return (
    <AbsoluteFill
      style={{
        background:
          "linear-gradient(135deg, #090909 0%, #111318 46%, #080808 100%)",
        color: "white",
        fontFamily: "Avenir Next, Segoe UI, Inter, sans-serif",
        overflow: "hidden",
      }}
    >
      <div
        style={{
          position: "absolute",
          inset: 0,
          backgroundImage:
            "linear-gradient(rgba(255,255,255,0.045) 1px, transparent 1px), linear-gradient(90deg, rgba(255,255,255,0.045) 1px, transparent 1px)",
          backgroundSize: "42px 42px",
          opacity: 0.42,
        }}
      />
      <div
        style={{
          position: "absolute",
          left: `${scan}%`,
          top: 0,
          width: 2,
          height: "100%",
          background: `linear-gradient(180deg, transparent, ${scene.accent}, transparent)`,
          opacity: 0.35,
          filter: "blur(0.5px)",
        }}
      />

      <div style={{ position: "absolute", inset: 44, display: "flex", gap: 28 }}>
        <div
          style={{
            flex: 1.2,
            borderRadius: 24,
            border: "1px solid rgba(255,255,255,0.1)",
            background: "rgba(8,8,8,0.72)",
            boxShadow: `0 30px 90px rgba(0,0,0,0.45), 0 0 70px ${scene.accent}22`,
            transform: `translateY(${(1 - enter) * 24}px) scale(${0.98 + enter * 0.02})`,
            opacity: enter,
            padding: 24,
          }}
        >
          <div style={{ display: "flex", alignItems: "center", gap: 10, marginBottom: 22 }}>
            <MonitorDown size={18} color={scene.accent} />
              <span style={{ color: scene.accent, fontSize: 12, fontWeight: 800, letterSpacing: 2 }}>
                LIVE TRANSCRIPT
            </span>
          </div>

          <div style={{ display: "grid", gridTemplateColumns: "1fr 0.82fr", gap: 18 }}>
            <div style={{ display: "flex", flexDirection: "column", gap: 14 }}>
              {transcript.map((line, index) => {
                  const rowIn = Math.max(0.96, clamp(localFrame, [index * 10, index * 10 + 18], [0, 1]));
                return (
                  <div
                    key={line}
                    style={{
                      border: "1px solid rgba(255,255,255,0.08)",
                      borderRadius: 16,
                      background: index === 1 ? "rgba(254,209,4,0.08)" : "rgba(255,255,255,0.04)",
                      padding: "13px 14px",
                      opacity: rowIn,
                      transform: `translateX(${(1 - rowIn) * -18}px)`,
                    }}
                  >
                    <div style={{ color: index === 1 ? scene.accent : "#94a3b8", fontSize: 11, fontWeight: 700, marginBottom: 6 }}>
                      {index === 0 ? "INTERVIEWER" : index === 1 ? "AI COACH" : "NEXT PROMPT"}
                    </div>
                    <div style={{ color: "#e5e7eb", fontSize: 15, lineHeight: 1.35 }}>{line}</div>
                  </div>
                );
              })}
              <div style={{ display: "flex", alignItems: "center", gap: 8, color: "#94a3b8", fontSize: 12 }}>
                <AudioLines size={16} color={scene.accent} />
                {[0, 1, 2, 3, 4, 5, 6].map((bar) => {
                  const height = interpolate((frame + bar * 5) % 42, [0, 21, 42], [8, 28, 8]);
                  return <div key={bar} style={{ width: 4, height, borderRadius: 8, background: scene.accent }} />;
                })}
              </div>
            </div>

            <div
              style={{
                borderRadius: 18,
                border: `1px solid ${scene.accent}55`,
                background: `linear-gradient(180deg, ${scene.accent}18, rgba(255,255,255,0.035))`,
                padding: 18,
              }}
            >
              <div style={{ display: "flex", alignItems: "center", gap: 10, marginBottom: 16 }}>
                <div
                  style={{
                    width: 34,
                    height: 34,
                    borderRadius: 12,
                    display: "grid",
                    placeItems: "center",
                    background: `${scene.accent}20`,
                    border: `1px solid ${scene.accent}55`,
                  }}
                >
                  <Icon size={18} color={scene.accent} />
                </div>
                <div>
                  <div style={{ color: scene.accent, fontSize: 11, fontWeight: 800, letterSpacing: 1.8 }}>{scene.label}</div>
                  <div style={{ color: "white", fontSize: 18, fontWeight: 800 }}>{scene.title}</div>
                </div>
              </div>
              <div style={{ color: "#cbd5e1", fontSize: 15, lineHeight: 1.45 }}>{scene.body}</div>
              <div style={{ marginTop: 18, display: "grid", gridTemplateColumns: "1fr 1fr", gap: 10 }}>
                {["2.1s latency", "10+ languages", "Stripe billing", "macOS + Windows"].map((item) => (
                  <div key={item} style={{ borderRadius: 12, background: "rgba(0,0,0,0.28)", padding: 10, color: "#f8fafc", fontSize: 12 }}>
                    {item}
                  </div>
                ))}
              </div>
            </div>
          </div>
        </div>

        <div
          style={{
            width: 210,
            display: "flex",
            flexDirection: "column",
            gap: 12,
            opacity: 0.96,
          }}
        >
          {scenes.map((item, index) => {
            const active = index === sceneIndex;
            return (
              <div
                key={item.label}
                style={{
                  borderRadius: 16,
                  padding: 14,
                  border: `1px solid ${active ? item.accent : "rgba(255,255,255,0.08)"}`,
                  background: active ? `${item.accent}18` : "rgba(255,255,255,0.035)",
                  color: active ? "white" : "#94a3b8",
                }}
              >
                <div style={{ fontSize: 11, fontWeight: 800, letterSpacing: 1.6 }}>{item.label}</div>
                <div style={{ marginTop: 6, fontSize: 13, lineHeight: 1.3 }}>{item.title}</div>
              </div>
            );
          })}
          <div style={{ marginTop: "auto", borderRadius: 18, background: "#fed104", color: "#1a0f00", padding: 16, fontWeight: 900, fontSize: 16 }}>
            Download desktop app
          </div>
        </div>
      </div>

      <Bot
        size={120}
        color={scene.accent}
        style={{ position: "absolute", right: 30, bottom: 20, opacity: 0.08 }}
      />
    </AbsoluteFill>
  );
}

export function SoftwareReel() {
  return (
    <section id="software" className="relative scroll-mt-28 overflow-hidden bg-[#0a0a0a] px-6 py-16">
      <div className="mx-auto max-w-7xl">
        <div className="mb-8 max-w-3xl">
          <p className="mb-3 text-xs font-bold uppercase tracking-[0.24em] text-[#fed104]">
            Product visual
          </p>
          <h2 className="text-3xl font-black tracking-normal text-white md:text-5xl">
            See the desktop assistant, account dashboard, and download flow in one motion story.
          </h2>
        </div>
        <div className="overflow-hidden rounded-[1.5rem] border border-white/10 bg-black shadow-[0_30px_100px_rgba(0,0,0,0.55)]">
          <Player
            component={MeetingFlowReel}
            durationInFrames={198}
            fps={30}
            compositionWidth={1280}
            compositionHeight={720}
            acknowledgeRemotionLicense
            autoPlay
            loop
            muted
            controls={false}
            style={{ width: "100%", aspectRatio: "16 / 9" }}
          />
        </div>
      </div>
    </section>
  );
}
