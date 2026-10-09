import { strict as assert } from "node:assert";
import { secretsMatch } from "./secret-compare.ts";

Deno.test("only the exact secret matches", async () => {
  assert.equal(await secretsMatch("s3cret-value", "s3cret-value"), true);
  assert.equal(await secretsMatch("s3cret-valuX", "s3cret-value"), false);
  assert.equal(await secretsMatch("s3cret", "s3cret-value"), false);
  assert.equal(await secretsMatch("", "s3cret-value"), false);
  assert.equal(await secretsMatch(null, "s3cret-value"), false);
});

Deno.test("an unset expected secret never matches, not even an empty header", async () => {
  assert.equal(await secretsMatch("", ""), false);
  assert.equal(await secretsMatch("anything", ""), false);
});
