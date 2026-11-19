import { NextResponse, type NextRequest } from "next/server";
import { createServerClient } from "@supabase/ssr";
import { appConfig } from "@/lib/config";

/**
 * Header carrying the path being served, for server components.
 *
 * A React Server Component cannot see its own URL, so `requireAdmin()` had to
 * hardcode `?next=/admin` when bouncing a signed-out visitor to sign-in. Any
 * deep link into the panel — the user row in a support ticket, a bookmarked
 * /admin/health — therefore lost its destination at the door and dropped the
 * operator on the overview to navigate again.
 */
export const PATHNAME_HEADER = "x-pathname";

export async function updateSession(request: NextRequest) {
  // Downstream server components and route handlers read the cookies that
  // `NextResponse.next({ request: { headers } })` captured when it was built. A
  // refresh rewrites the session cookies mid-request, so the response is built
  // again afterwards from the updated request or they would still see the
  // expired access token and the refresh token that was just spent.
  const forward = () => {
    const requestHeaders = new Headers(request.headers);
    requestHeaders.set(
      PATHNAME_HEADER,
      `${request.nextUrl.pathname}${request.nextUrl.search}`,
    );
    return NextResponse.next({ request: { headers: requestHeaders } });
  };
  let response = forward();
  const refreshed: { name: string; value: string; options: Parameters<typeof response.cookies.set>[2] }[] = [];

  const supabase = createServerClient(
    appConfig.supabaseUrl,
    appConfig.supabaseAnonKey,
    {
      cookies: {
        getAll() {
          return request.cookies.getAll();
        },
        setAll(cookiesToSet) {
          cookiesToSet.forEach(({ name, value, options }) => {
            request.cookies.set(name, value);
            const index = refreshed.findIndex((cookie) => cookie.name === name);
            if (index >= 0) refreshed.splice(index, 1);
            refreshed.push({ name, value, options });
          });
          response = forward();
          refreshed.forEach(({ name, value, options }) => response.cookies.set(name, value, options));
        }
      }
    }
  );

  try {
    // Refreshes an expired session (writing the new cookies above) and
    // verifies the JWT against cached public keys. Unlike getUser() it does
    // not call Supabase Auth on every request, which was a network round trip
    // in front of every page.
    await supabase.auth.getClaims();
  } catch (error) {
    // The middleware also protects public pages. Preserve their availability
    // during an Auth outage; protected routes still verify the session at the
    // page or API boundary before exposing private data.
    console.warn("Supabase auth session refresh failed in middleware", error);
  }

  return response;
}
