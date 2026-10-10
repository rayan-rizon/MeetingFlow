import { ImageResponse } from "next/og";

/**
 * Social preview card, generated at build time.
 *
 * This replaces the old square 735x735 app icon. Every social and chat unfurler
 * crops to roughly 1.91:1, so a square icon was being letterboxed into a small
 * centred badge with no words on it — the largest, most clickable surface the
 * brand gets anywhere, spent on a logo nobody recognises yet. Words in the card
 * are what earn the click.
 */
export const alt =
  "Meeting Flow — live AI answers, document and screen context, transcription and reports";
export const size = { width: 1200, height: 630 };
export const contentType = "image/png";

export default function OpengraphImage() {
  return new ImageResponse(
    (
      <div
        style={{
          width: "100%",
          height: "100%",
          display: "flex",
          flexDirection: "column",
          justifyContent: "space-between",
          background:
            "linear-gradient(135deg, #000000 0%, #08080a 55%, #140b05 100%)",
          padding: "72px 80px",
          fontFamily: "sans-serif",
        }}
      >
        <div style={{ display: "flex", alignItems: "center", gap: 16 }}>
          <div
            style={{
              width: 44,
              height: 44,
              borderRadius: 12,
              background: "linear-gradient(135deg, #ff7722, #ff5500)",
              display: "flex",
            }}
          />
          <div
            style={{
              fontSize: 30,
              fontWeight: 700,
              color: "#f5f5f7",
              letterSpacing: "-0.02em",
            }}
          >
            Meeting Flow
          </div>
        </div>

        <div style={{ display: "flex", flexDirection: "column", gap: 24 }}>
          <div
            style={{
              fontSize: 76,
              fontWeight: 800,
              lineHeight: 1.05,
              letterSpacing: "-0.04em",
              color: "#f5f5f7",
              display: "flex",
              flexDirection: "column",
            }}
          >
            <span>Live AI answers.</span>
            <span style={{ color: "#ff7a33" }}>Your own context.</span>
          </div>
          <div
            style={{
              fontSize: 30,
              color: "#a1a1aa",
              lineHeight: 1.4,
              maxWidth: 900,
            }}
          >
            Answers grounded in your documents and screen, live meeting
            transcription and post-call reports.
          </div>
        </div>

        <div style={{ display: "flex", gap: 14 }}>
          {["Zoom", "Google Meet", "Teams", "Webex", "On-device option"].map(
            (label) => (
              <div
                key={label}
                style={{
                  display: "flex",
                  fontSize: 22,
                  color: "#c7bfb1",
                  border: "1px solid rgba(255,255,255,0.14)",
                  borderRadius: 999,
                  padding: "10px 22px",
                }}
              >
                {label}
              </div>
            ),
          )}
        </div>
      </div>
    ),
    size,
  );
}
