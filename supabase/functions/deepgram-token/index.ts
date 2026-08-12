import "jsr:@supabase/functions-js/edge-runtime.d.ts";

// Retired security boundary. A client-held provider credential can be copied
// and used to open sockets that bypass Meeting Flow's concurrency and billing
// controls. Flux now runs through the authenticated `flux-relay` WebSocket,
// where the provider key never leaves the server.

Deno.serve(() =>
  new Response(
    JSON.stringify({
      error: "Direct Flux credentials are no longer issued",
      replacement: "flux-relay",
    }),
    {
      status: 410,
      headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
    },
  )
);
