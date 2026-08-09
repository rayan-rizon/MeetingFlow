import { Geist, Geist_Mono, Instrument_Sans } from "next/font/google";

/**
 * Typography.
 *
 * display  Instrument Sans · slightly narrow grotesk with tight apertures. It
 *          holds a 4rem headline without looking like a system font, and
 *          stays legible when set tight.
 * body     Geist · neutral, high x-height, built for interface copy at 13–15px.
 * mono     Geist Mono · eyebrows, keyboard chips and every number in the
 *          product, so columns of figures align and do not jitter.
 *
 * All three are variable fonts, so each ships as one file per family rather
 * than one per weight.
 *
 * The variables are named `*-face` because Tailwind v4's `@theme` owns
 * `--font-display` / `--font-sans` / `--font-mono`: globals.css composes
 * `--font-display: var(--font-display-face), <fallbacks>`. Keeping them
 * separate stops next/font's `<html>`-scoped declaration from shadowing the
 * theme token that generates the utility.
 */

export const fontDisplay = Instrument_Sans({
  subsets: ["latin"],
  variable: "--font-display-face",
  display: "swap",
  axes: ["wdth"],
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
});

export const fontClassNames = [
  fontDisplay.variable,
  fontBody.variable,
  fontMono.variable,
].join(" ");
