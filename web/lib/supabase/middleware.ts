import { NextResponse, type NextRequest } from "next/server";
import { createServerClient } from "@supabase/ssr";
import { appConfig } from "@/lib/config";

export async function updateSession(request: NextRequest) {
  const response = NextResponse.next({
    request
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
