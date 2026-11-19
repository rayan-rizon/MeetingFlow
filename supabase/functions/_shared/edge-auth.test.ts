import { strict as assert } from "node:assert";
import { setClient } from "../../../Tests/security/supabase-stub.ts";
import { bearerUser, requireAdmin } from "./edge-auth.ts";
import { JSON_HEADERS, jsonResponder } from "./http.ts";

const json = jsonResponder(JSON_HEADERS);
const request = (authorization?: string) =>
  new Request("https://test.invalid", { headers: authorization ? { Authorization: authorization } : {} });
const service = (user: unknown) => ({
  auth: { getUser: (token: string) => Promise.resolve({ data: { user: token === "good" ? user : null }, error: null }) },
});

Deno.test("a signed-in user comes back with an email, empty when there is none", async () => {
  const db = service({ id: "u1" });
  assert.deepEqual(await bearerUser(request("Bearer good"), db, json), { id: "u1", email: "" });
});

Deno.test("the Bearer scheme is matched case-insensitively", async () => {
  const db = service({ id: "u1" });
  for (const header of ["bearer good", "BEARER good", "Bearer   good"]) {
    assert.deepEqual(await bearerUser(request(header), db, json), { id: "u1", email: "" }, header);
  }
});

Deno.test("a missing or rejected token is a 401 with the caller's wording", async () => {
  const db = service({ id: "u1" });
  const missing = await bearerUser(request(), db, json) as Response;
  assert.equal(missing.status, 401);
  assert.equal((await missing.json()).error, "Missing authorization");
  const invalid = await bearerUser(request("Bearer bad"), db, json, { missing: "m", invalid: "Sign in." }) as Response;
  assert.equal(invalid.status, 401);
  assert.equal((await invalid.json()).error, "Sign in.");
});

function adminClient(user: unknown, role: { data: unknown; error: unknown }) {
  Deno.env.set("SUPABASE_URL", "https://test.invalid");
  Deno.env.set("SUPABASE_ANON_KEY", "anon");
  Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "service");
  setClient({
    auth: { getUser: () => Promise.resolve({ data: { user }, error: null }) },
    from: () => ({ select: () => ({ eq: () => ({ maybeSingle: () => Promise.resolve(role) }) }) }),
  });
}

Deno.test("staff get the service client back", async () => {
  adminClient({ id: "u1" }, { data: { role: "admin" }, error: null });
  const staff = await requireAdmin(request("Bearer t"), json, "Admin access required.");
  assert.ok(!(staff instanceof Response));
  assert.equal(staff.user.id, "u1");
});

Deno.test("anyone else is refused", async () => {
  adminClient({ id: "u1" }, { data: { role: "user" }, error: null });
  const denied = await requireAdmin(request("Bearer t"), json, "Admin access required.") as Response;
  assert.equal(denied.status, 403);
  assert.equal((await denied.json()).error, "Admin access required.");

  adminClient({ id: "u1" }, { data: null, error: { message: "db" } });
  assert.equal((await requireAdmin(request("Bearer t"), json, "x") as Response).status, 403);

  adminClient(null, { data: null, error: null });
  assert.equal((await requireAdmin(request("Bearer t"), json, "x") as Response).status, 401);
  assert.equal((await requireAdmin(request(), json, "x") as Response).status, 401);
});
