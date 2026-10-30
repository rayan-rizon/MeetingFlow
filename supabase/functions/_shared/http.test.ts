import { assert, assertEquals, assertFalse } from "https://deno.land/std@0.224.0/assert/mod.ts";
import {
  CORS_HEADERS,
  isAllowedWebReturnUrl,
  JSON_HEADERS,
  jsonResponder,
  NO_STORE_JSON_HEADERS,
  RFC_UUID,
  UUID_SHAPE,
} from "./http.ts";

Deno.test("a responder sends its headers, a status and a JSON body", async () => {
  const response = jsonResponder(NO_STORE_JSON_HEADERS)({ ok: true }, 201);
  assertEquals(response.status, 201);
  assertEquals(response.headers.get("Cache-Control"), "no-store");
  assertEquals(response.headers.get("Access-Control-Allow-Origin"), "*");
  assertEquals(await response.json(), { ok: true });
});

Deno.test("a responder defaults to 200 and merges extra headers over its own", () => {
  const response = jsonResponder(JSON_HEADERS)({}, undefined, { "Content-Type": "text/plain", "Retry-After": "5" });
  assertEquals(response.status, 200);
  assertEquals(response.headers.get("Content-Type"), "text/plain");
  assertEquals(response.headers.get("Retry-After"), "5");
  assertEquals(response.headers.get("Cache-Control"), null);
});

Deno.test("header sets build on one another", () => {
  assertEquals(JSON_HEADERS["Access-Control-Allow-Headers"], CORS_HEADERS["Access-Control-Allow-Headers"]);
  assertEquals(NO_STORE_JSON_HEADERS["Content-Type"], "application/json");
});

Deno.test("the two UUID checks differ only on version and variant bits", () => {
  const v4 = "6f1d2c3a-1b2c-4d5e-8f90-a1b2c3d4e5f6";
  const v7 = "018f2c3a-1b2c-7d5e-bf90-a1b2c3d4e5f6";
  const nil = "00000000-0000-0000-0000-000000000000";
  assert(RFC_UUID.test(v4) && RFC_UUID.test(v7) && RFC_UUID.test(v4.toUpperCase()));
  assertFalse(RFC_UUID.test(nil));
  assert(UUID_SHAPE.test(nil) && UUID_SHAPE.test(v4));
  assertFalse(UUID_SHAPE.test(`${v4}0`));
  assertFalse(UUID_SHAPE.test("not-a-uuid"));
});

Deno.test("web return URLs are local development or a configured https origin", () => {
  Deno.env.set("SITE_URL", "https://meetingflow.example/");
  Deno.env.set("CHECKOUT_RETURN_ORIGINS", " https://a.example ,not a url,");
  const allowed = (value: string) => isAllowedWebReturnUrl(new URL(value));
  assert(allowed("http://localhost:3000/x") && allowed("http://127.0.0.1/x"));
  assert(allowed("https://meetingflow.example/dashboard") && allowed("https://a.example/x"));
  assertFalse(allowed("http://meetingflow.example/x"));
  assertFalse(allowed("https://evil.example/x"));
  assertFalse(allowed("https://localhost/x"));
  assertFalse(allowed("meetingflow://settings"));
});
