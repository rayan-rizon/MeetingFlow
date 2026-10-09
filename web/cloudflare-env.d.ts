import type { SecurityBindings } from "./lib/cloudflare/edge-policy";

declare global {
  // eslint-disable-next-line @typescript-eslint/no-empty-object-type -- Merge project bindings into OpenNext's runtime environment.
  interface CloudflareEnv extends SecurityBindings {}
}

export {};
