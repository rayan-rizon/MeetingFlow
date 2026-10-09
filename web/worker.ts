// eslint-disable-next-line @typescript-eslint/ban-ts-comment -- This generated JS module is absent on a fresh checkout and has no stable declaration file.
// @ts-ignore OpenNext generates this module during cf:build.
import handler from "./.open-next/worker.js";
import { handleEdgeRequest, type EdgeCache } from "./lib/cloudflare/edge-policy";

const worker = {
  async fetch(request: Request, env: CloudflareEnv, ctx: { waitUntil(promise: Promise<unknown>): void }) {
    return handleEdgeRequest(request, env, ctx,
      (cleanRequest) => handler.fetch(cleanRequest, env, ctx), (caches as CacheStorage & { default: EdgeCache }).default);
  },
};

export default worker;
