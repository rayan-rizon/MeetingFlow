import { Geist, Geist_Mono, Instrument_Sans, Plus_Jakarta_Sans } from "next/font/google";

/**
 * Typography.
 *
 * display  Instrument Sans · slightly narrow grotesk with tight apertures.
 * body     Geist · neutral, high x-height, built for interface copy at 13–15px.
 * mono     Geist Mono · eyebrows, keyboard chips and every number in the product.
 * badge    Plus Jakarta Sans · modern, geometric, crisp micro-badge typography.
 */

export const fontDisplay = Instrument_Sans({
  subsets: ["latin"],
  variable: "--font-display-face",
  display: "swap",
});

export const fontBody = Geist({
  subsets: ["latin"],
  variable: "--font-body-face",
  display: "swap",
});

export const fontMono = Geist_Mono({
  subsets: ["latin"],
  variable: "--font-mono-face",
  display: "swap",
  // No monospace text appears above the fold on the marketing homepage.
  preload: false,
});

export const fontBadge = Plus_Jakarta_Sans({
  subsets: ["latin"],
  variable: "--font-badge-face",
  display: "swap",
});

export const fontClassNames = [
  fontDisplay.variable,
  fontBody.variable,
  fontMono.variable,
  fontBadge.variable,
].join(" ");
