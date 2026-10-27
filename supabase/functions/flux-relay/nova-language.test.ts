import { strict as assert } from "node:assert";
import { NOVA_MULTI_LANGUAGES, NOVA_PINNED_LANGUAGES, novaLeaseModel, novaStreamingLanguage } from "./nova-language.ts";

Deno.test("Bangla and other languages outside multi are pinned", () => {
  assert.equal(novaStreamingLanguage("bn"), "bn");
  assert.equal(novaStreamingLanguage(" BN_in "), "bn");
  for (const code of NOVA_PINNED_LANGUAGES) assert.equal(novaStreamingLanguage(code), code);
});

Deno.test("multi languages, auto-detect and unknown input keep code-switching", () => {
  for (const code of NOVA_MULTI_LANGUAGES) assert.equal(novaStreamingLanguage(code), "multi");
  for (const input of ["auto", "", "en-US", "xx"]) assert.equal(novaStreamingLanguage(input), "multi");
});

Deno.test("multi lanes lease at the Multilingual rate, pinned lanes at monolingual", () => {
  assert.equal(novaLeaseModel("en"), "nova-3-multi");
  assert.equal(novaLeaseModel("auto"), "nova-3-multi");
  assert.equal(novaLeaseModel("bn"), "nova-3");
});
