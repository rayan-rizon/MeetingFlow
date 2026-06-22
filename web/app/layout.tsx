import type { Metadata } from "next";
import "@/app/globals.css";
import { TopNav } from "@/components/app/top-nav";
import { PageTransition } from "@/components/app/page-transition";
import { createClient } from "@/lib/supabase/server";
import { appConfig } from "@/lib/config";

export const metadata: Metadata = {
  title: "Meeting Flow | Interview Intelligence Control Surface",
  description:
    "Meeting Flow combines native desktop clients with a Supabase and Stripe web control surface for setup, billing, and account workflows.",
  metadataBase: new URL(appConfig.siteUrl),
  icons: {
    icon: [{ url: "/icon.png", type: "image/png" }],
    apple: [{ url: "/icon.png", type: "image/png" }],
  },
  openGraph: {
    title: "Meeting Flow | Interview Intelligence Control Surface",
    description:
      "Meeting Flow combines native desktop clients with a Supabase and Stripe web control surface for setup, billing, and account workflows.",
    images: [{ url: "/icon.png", width: 735, height: 735, alt: "Meeting Flow" }],
  },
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
      <body className="min-h-screen bg-graphite font-sans text-white antialiased overflow-x-hidden">
        <TopNav isAuthenticated={Boolean(user)} />
        <PageTransition>
          {children}
        </PageTransition>
      </body>
    </html>
  );
}
