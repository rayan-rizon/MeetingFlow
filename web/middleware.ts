// Cloudflare OpenNext supports Edge middleware; Next.js Node proxy remains experimental.
import { NextResponse, type NextRequest } from "next/server";
import { updateSession } from "@/lib/supabase/middleware";
import { appConfig } from "@/lib/config";

export async function middleware(request: NextRequest) {
  // Vercel previously supplied this redirect at the domain boundary.
  if (request.nextUrl.hostname === "meetingflowapp.com") {
    const canonical = new URL(appConfig.siteUrl);
    canonical.pathname = request.nextUrl.pathname;
    canonical.search = request.nextUrl.search;
    return NextResponse.redirect(canonical, 308);
  }

  const isWorkerPreview = request.nextUrl.hostname.endsWith(".workers.dev");
  if (isWorkerPreview && request.nextUrl.pathname === "/robots.txt") {
    return new NextResponse("User-agent: *\nDisallow: /\n", {
      headers: {
        "Content-Type": "text/plain; charset=utf-8",
        "X-Robots-Tag": "noindex, nofollow",
      },
    });
  }

  const response = await updateSession(request);
  if (isWorkerPreview) {
    response.headers.set("X-Robots-Tag", "noindex, nofollow");
  }
  return response;
}

export const config = {
  matcher: [
    "/((?!_next/static|_next/image|monitoring$|favicon.ico|.*\\.(?:svg|png|jpg|jpeg|gif|webp)$).*)"
  ]
};
