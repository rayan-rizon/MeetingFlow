import { NextResponse } from "next/server";
import type { SecurityBindings } from "../../lib/cloudflare/edge-policy";

export const authState = {
  env: {} as SecurityBindings,
  cf: undefined as { country: string } | undefined,
  background: [] as Promise<unknown>[],
  downloadWrites: [] as Record<string, unknown>[],
  downloadError: null as null | { code: string },
  countryWrites: [] as { country_code: string }[],
  adminAvailable: true,
  calls: [] as { method: string; input: unknown }[],
  session: false,
  error: null as null | { status: number },
  user: { id: "test-user", email: "test@example.com" } as { id: string; email: string } | null,
  claims: null as Record<string, unknown> | null,
  accessToken: null as string | null,
  rpcError: null as null | { code: string; message: string },
  catalogue: { data: [] as Record<string, unknown>[] | null, error: null as null | { code: string; message: string } },
};

export function getCloudflareContext() { return { env: authState.env, cf: authState.cf, ctx: { waitUntil(task: Promise<unknown>) { authState.background.push(task); } } }; }
export async function createClient() {
  return { auth: {
    async exchangeCodeForSession(code: string) { authState.calls.push({ method: "exchange", input: code }); return { data: { user: authState.user }, error: authState.error }; },
    async signInWithPassword(input: unknown) { authState.calls.push({ method: "signin", input }); return { data: { user: authState.user }, error: authState.error }; },
    async signUp(input: unknown) { authState.calls.push({ method: "signup", input }); return { data: { user: authState.user, session: authState.session ? {} : null }, error: authState.error }; },
    async resetPasswordForEmail(email: string, input: unknown) { authState.calls.push({ method: "reset", input: { email, ...input as object } }); return { error: authState.error }; },
    async getUser(token?: string) {
      if (token) authState.calls.push({ method: "getUser", input: token });
      return { data: { user: authState.user }, error: authState.error };
    },
    async getSession() { return { data: { session: authState.accessToken ? { access_token: authState.accessToken } : null }, error: null }; },
    async getClaims() { return { data: authState.claims ? { claims: authState.claims } : null, error: null }; },
    async signOut() { authState.calls.push({ method: "signout", input: null }); return { error: null }; },
  },
  async rpc(name: string) { authState.calls.push({ method: "rpc", input: name }); return { error: authState.rpcError }; },
  from(table: string) {
    authState.calls.push({ method: "from", input: table });
    const result = () => ({ data: authState.catalogue.error ? null : authState.catalogue.data, error: authState.catalogue.error });
    const query = { select: () => query, eq: () => query, order: () => query, then: (resolve: (value: ReturnType<typeof result>) => unknown) => resolve(result()) };
    return query;
  },
  };
}

// Route handlers only need NextResponse.json, which is a standard Response.
export { NextResponse };

export function createAdminClient() {
  if (!authState.adminAvailable) return null;
  return { from() { return {
    upsert(value: Record<string, unknown>) { return { async abortSignal() { authState.downloadWrites.push(value); return { error: authState.downloadError }; } }; },
    update(value: { country_code: string }) {
    return { eq() { return { async is() { authState.countryWrites.push(value); return { error: null }; } }; } };
  } }; } };
}
