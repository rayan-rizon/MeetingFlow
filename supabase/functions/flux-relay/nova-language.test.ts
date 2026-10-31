import { strict as assert } from "node:assert";
import { NOVA_MULTI_LANGUAGES, NOVA_PINNED_LANGUAGES, novaLeaseModel, novaStreamingLanguage } from "./nova-language.ts";

Deno.test("Bangla and other languages outside multi are pinned", () => {
  assert.equal(novaStreamingLanguage("bn"), "bn");
  assert.equal(novaStreamingLanguage(" BN_in "), "bn");
  for (const code of NOVA_PINNED_LANGUAGES) assert.equal(novaStreamingLanguage(code), code);
});

Deno.test("the speaker lane keeps code-switching for multi languages, auto-detect and unknown input", () => {
  for (const code of NOVA_MULTI_LANGUAGES) assert.equal(novaStreamingLanguage(code), "multi");
  for (const input of ["auto", "", "xx"]) assert.equal(novaStreamingLanguage(input), "multi");
  for (const code of NOVA_MULTI_LANGUAGES) assert.equal(novaStreamingLanguage(code, "system-audio"), "multi");
});

Deno.test("the microphone lane is pinned to the meeting language, English included", () => {
  assert.equal(novaStreamingLanguage("en", "microphone"), "en");
  assert.equal(novaStreamingLanguage("en-US", "microphone"), "en");
  for (const code of NOVA_MULTI_LANGUAGES) assert.equal(novaStreamingLanguage(code, "microphone"), code);
  for (const code of NOVA_PINNED_LANGUAGES) assert.equal(novaStreamingLanguage(code, "microphone"), code);
});

Deno.test("auto-detect and unknown languages stay on multi on the microphone lane", () => {
  for (const input of ["auto", "", "xx", "multi"]) assert.equal(novaStreamingLanguage(input, "microphone"), "multi");
});

Deno.test("multi lanes lease at the Multilingual rate, pinned lanes at monolingual", () => {
  assert.equal(novaLeaseModel("en"), "nova-3-multi");
  assert.equal(novaLeaseModel("en", "system-audio"), "nova-3-multi");
  assert.equal(novaLeaseModel("en", "microphone"), "nova-3");
  assert.equal(novaLeaseModel("auto", "microphone"), "nova-3-multi");
  assert.equal(novaLeaseModel("bn"), "nova-3");
});
