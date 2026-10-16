import { NextResponse } from "next/server";
import type { SecurityBindings } from "../../lib/cloudflare/edge-policy";

export const authState = {
  env: {} as SecurityBindings,
  calls: [] as { method: string; input: unknown }[],
  session: false,
  error: null as null | { status: number },
  user: { id: "test-user", email: "test@example.com" } as { id: string; email: string } | null,
  claims: null as Record<string, unknown> | null,
  rpcError: null as null | { code: string; message: string },
};

export function getCloudflareContext() { return { env: authState.env }; }
export async function createClient() {
  return { auth: {
    async exchangeCodeForSession(code: string) { authState.calls.push({ method: "exchange", input: code }); return { error: authState.error }; },
    async signInWithPassword(input: unknown) { authState.calls.push({ method: "signin", input }); return { error: authState.error }; },
    async signUp(input: unknown) { authState.calls.push({ method: "signup", input }); return { data: { session: authState.session ? {} : null }, error: authState.error }; },
    async resetPasswordForEmail(email: string, input: unknown) { authState.calls.push({ method: "reset", input: { email, ...input as object } }); return { error: authState.error }; },
    async getUser() { return { data: { user: authState.user } }; },
    async getClaims() { return { data: authState.claims ? { claims: authState.claims } : null, error: null }; },
    async signOut() { authState.calls.push({ method: "signout", input: null }); return { error: null }; },
  },
  async rpc(name: string) { authState.calls.push({ method: "rpc", input: name }); return { error: authState.rpcError }; },
  };
}

// Route handlers only need NextResponse.json, which is a standard Response.
export { NextResponse };
