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
  const requestHeaders = new Headers(request.headers);
  requestHeaders.set(
    PATHNAME_HEADER,
    `${request.nextUrl.pathname}${request.nextUrl.search}`,
  );

  const response = NextResponse.next({
    request: { headers: requestHeaders }
  });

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
            response.cookies.set(name, value, options);
          });
        }
      }
    }
  );

  try {
    await supabase.auth.getUser();
  } catch (error) {
    // The middleware also protects public pages. Preserve their availability
    // during an Auth outage; protected routes still verify the session at the
    // page or API boundary before exposing private data.
    console.warn("Supabase auth session refresh failed in middleware", error);
  }

  return response;
}
