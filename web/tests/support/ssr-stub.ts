// Stand-in for @supabase/ssr in tests: `getClaims()` behaves like a session refresh
// by writing new cookies through the configured `setAll`.
type Cookies = { getAll(): { name: string; value: string }[]; setAll(c: { name: string; value: string; options: Record<string, unknown> }[]): void };
export const ssrState: { refresh: { name: string; value: string }[] | null; throwOnClaims: boolean } = { refresh: null, throwOnClaims: false };

export function createServerClient(_url: string, _key: string, options: { cookies: Cookies }) {
  return {
    auth: {
      async getClaims() {
        options.cookies.getAll();
        if (ssrState.throwOnClaims) throw new Error("auth outage");
        if (ssrState.refresh) options.cookies.setAll(ssrState.refresh.map((c) => ({ ...c, options: { path: "/", httpOnly: false } })));
        return { data: { claims: {} }, error: null };
      },
    },
  };
}
