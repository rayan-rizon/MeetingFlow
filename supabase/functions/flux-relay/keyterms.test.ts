import { strict as assert } from "node:assert";
import { keytermsFromQuery, MAX_KEYTERMS, sanitizeKeyterms } from "./keyterms.ts";

Deno.test("real names and technical terms pass through", () => {
  assert.deepEqual(
    sanitizeKeyterms(["Rayan", "PostgreSQL", "C++", "C#", ".NET", "Node.js", "K8s", "O'Brien", "রায়ান"]),
    ["Rayan", "PostgreSQL", "C++", "C#", ".NET", "Node.js", "K8s", "O'Brien", "রায়ান"],
  );
});

Deno.test("unsafe, empty, overlong and duplicate terms are dropped", () => {
  assert.deepEqual(
    sanitizeKeyterms(["", " ", "a", "<script>", "x\"y", "a,b", "A".repeat(41), "AWS", "aws", "  Stripe  ", "-dash"]),
    ["AWS", "Stripe"],
  );
});

Deno.test("the list is capped", () => {
  const many = Array.from({ length: 50 }, (_, i) => `Term${i}`);
  assert.equal(sanitizeKeyterms(many).length, MAX_KEYTERMS);
});

Deno.test("terms are read from repeated keyterm parameters", () => {
  const url = new URL("wss://relay/flux?lane=microphone&keyterm=Rayan&keyterm=Stripe&keyterm=%3Cbad%3E");
  assert.deepEqual(keytermsFromQuery(url.searchParams), ["Rayan", "Stripe"]);
  assert.deepEqual(keytermsFromQuery(new URL("wss://relay/flux").searchParams), []);
});
