import { defineCloudflareConfig } from "@opennextjs/cloudflare";

const config = defineCloudflareConfig({});
// Next traces the CommonJS entry point, while OpenNext bundles the ESM entry.
config.buildCommand = "npm run build && node scripts/complete-opentelemetry-trace.mjs";

export default config;
