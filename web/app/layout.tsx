import type { Metadata } from "next";
import "@/app/globals.css";
import { TopNav } from "@/components/app/top-nav";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = {
  title: "Meeting Flow | AI Intervew Intelligence",
  description:
    "Meeting Flow is a premium intelligence layer for high-stakes meetings, interviews, and sessions.",
  metadataBase: new URL("http://localhost:3000")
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
        <div className="relative min-h-screen">
          {children}
        </div>
      </body>
    </html>
  );
}
