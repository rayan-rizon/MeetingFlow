import type { Metadata } from "next";
import { LandingPage } from "@/components/landing-primary/LandingPage";

export const metadata: Metadata = {
  // `absolute` so the root layout's "%s | Meeting Flow" template does not
  // append the brand name to a title that already contains it.
  title: {
    absolute: "Meeting Flow — Real-time AI meeting assistant for macOS & Windows",
  },
  description:
    "Meeting Flow transcribes your call on your own machine and drafts context-aware answers in an overlay nobody else can see. Built for interviews, sales calls and pitches.",
  alternates: { canonical: "/" },
};

export default function HomePage() {
  return <LandingPage />;
}
