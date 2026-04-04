import type { Metadata } from "next";
import { Manrope, Sora } from "next/font/google";
import "@/app/globals.css";
import { TopNav } from "@/components/app/top-nav";
import { PageTransition } from "@/components/app/page-transition";
import { createClient } from "@/lib/supabase/server";
import { appConfig } from "@/lib/config";

const displayFont = Sora({
  subsets: ["latin"],
  variable: "--font-display",
  weight: ["600", "700", "800"]
});

const bodyFont = Manrope({
  subsets: ["latin"],
  variable: "--font-body",
  weight: ["400", "500", "600", "700"]
});

export const metadata: Metadata = {
  title: "Meeting Flow | Interview Intelligence Control Surface",
  description:
    "Meeting Flow combines native desktop clients with a Supabase and Stripe web control surface for setup, billing, and account workflows.",
  metadataBase: new URL(appConfig.siteUrl),
  other: {
    preconnect: "https://images.unsplash.com",
    "dns-prefetch": "https://images.unsplash.com",
  },
};

export default async function RootLayout({
  children
}: Readonly<{
  children: React.ReactNode;
}>) {
  const supabase = await createClient();
  const {
    data: { user }
  } = await supabase.auth.getUser();

  return (
    <html lang="en">
      <body className={`${displayFont.variable} ${bodyFont.variable} min-h-screen bg-graphite font-sans text-white antialiased overflow-x-hidden`}>
        <TopNav isAuthenticated={Boolean(user)} />
        <PageTransition>
          {children}
        </PageTransition>
      </body>
    </html>
  );
}
