import { strict as assert } from "node:assert";
import {
  estimateBase64DecodedBytes,
  MAX_PROMPT_CHARACTERS,
  MAX_SYSTEM_INSTRUCTION_CHARACTERS,
  MAX_VISION_IMAGE_BYTES,
  validateGenerationPayload,
  validateVisionPayload,
} from "./payload-validation.ts";
import { MAX_OUTPUT_TOKENS } from "./credit-pricing.ts";

const problem = (body: unknown) => validateGenerationPayload(body);

Deno.test("a prompt is required, and bounded", () => {
  for (const body of [null, undefined, {}, { prompt: 3 }, { prompt: "" }, { prompt: "   \n" }]) {
    assert.deepEqual(problem(body), { error: "Prompt is required", status: 400 }, JSON.stringify(body));
  }
  assert.equal(problem({ prompt: "x".repeat(MAX_PROMPT_CHARACTERS) }), null);
  assert.deepEqual(problem({ prompt: "x".repeat(MAX_PROMPT_CHARACTERS + 1) }), { error: "Prompt payload too large", status: 413 });
});

Deno.test("a system instruction is optional, text, and bounded, under either spelling", () => {
  assert.equal(problem({ prompt: "hi" }), null);
  assert.equal(problem({ prompt: "hi", system_instruction: null }), null);
  for (const key of ["system_instruction", "systemInstruction"]) {
    assert.equal(problem({ prompt: "hi", [key]: "be brief" }), null, key);
    assert.deepEqual(problem({ prompt: "hi", [key]: 5 }), { error: "System instruction must be text", status: 400 }, key);
    assert.deepEqual(problem({ prompt: "hi", [key]: { text: "x" } }), { error: "System instruction must be text", status: 400 }, key);
    assert.equal(problem({ prompt: "hi", [key]: "x".repeat(MAX_SYSTEM_INSTRUCTION_CHARACTERS) }), null, key);
    assert.deepEqual(
      problem({ prompt: "hi", [key]: "x".repeat(MAX_SYSTEM_INSTRUCTION_CHARACTERS + 1) }),
      { error: "System instruction payload too large", status: 413 },
      key,
    );
  }
});

Deno.test("a null snake_case instruction falls back to the camelCase one", () => {
  assert.deepEqual(problem({ prompt: "hi", system_instruction: null, systemInstruction: 5 }), { error: "System instruction must be text", status: 400 });
});

Deno.test("the output limit is a whole number from 1 up to the ceiling, under either spelling", () => {
  const message = `maxOutputTokens must be an integer between 1 and ${MAX_OUTPUT_TOKENS}`;
  for (const key of ["maxOutputTokens", "max_output_tokens"]) {
    for (const ok of [1, 512, MAX_OUTPUT_TOKENS]) assert.equal(problem({ prompt: "hi", [key]: ok }), null, `${key}=${ok}`);
    assert.equal(problem({ prompt: "hi", [key]: null }), null, `${key}=null means unset`);
    for (const bad of [0, -1, MAX_OUTPUT_TOKENS + 1, 1.5, "100", NaN, Infinity]) {
      assert.deepEqual(problem({ prompt: "hi", [key]: bad }), { error: message, status: 400 }, `${key}=${String(bad)}`);
    }
  }
});

Deno.test("the first problem found is the one reported", () => {
  assert.deepEqual(
    problem({ prompt: "", system_instruction: 5, maxOutputTokens: 0 }),
    { error: "Prompt is required", status: 400 },
  );
  assert.deepEqual(
    problem({ prompt: "hi", system_instruction: 5, maxOutputTokens: 0 }),
    { error: "System instruction must be text", status: 400 },
  );
});

Deno.test("a base64 length is turned into the bytes it decodes to", () => {
  assert.equal(estimateBase64DecodedBytes(""), 0);
  assert.equal(estimateBase64DecodedBytes("AAAA"), 3);
  assert.equal(estimateBase64DecodedBytes("AAA="), 2);
  assert.equal(estimateBase64DecodedBytes("AA=="), 1);
  assert.equal(estimateBase64DecodedBytes("AA\n AA"), 3, "whitespace is ignored");
});

const image = { prompt: "what is this", image_base64: "AAAA", image_mime_type: "image/png" };

Deno.test("a vision request needs the generation fields, an image, and an allowed type", () => {
  assert.deepEqual(validateVisionPayload(image), { mimeType: "image/png" });
  assert.deepEqual(validateVisionPayload({ ...image, prompt: "" }), { error: "Prompt is required", status: 400 });
  for (const missing of [undefined, "", 7]) {
    assert.deepEqual(validateVisionPayload({ ...image, image_base64: missing }), { error: "Image payload is required", status: 400 });
  }
});

Deno.test("an image over the byte limit is too large, whatever its type", () => {
  const big = "A".repeat(Math.ceil((MAX_VISION_IMAGE_BYTES * 4) / 3) + 8);
  assert.deepEqual(validateVisionPayload({ ...image, image_base64: big }), { error: "Image payload too large", status: 413 });
  assert.deepEqual(
    validateVisionPayload({ ...image, image_base64: big, image_mime_type: "text/plain" }),
    { error: "Image payload too large", status: 413 },
    "size is judged before type",
  );
});

Deno.test("the image type is matched without regard to case or surrounding space, and must be allowed", () => {
  for (const type of ["image/jpeg", "image/png", "image/webp", "image/gif"]) {
    assert.deepEqual(validateVisionPayload({ ...image, image_mime_type: type }), { mimeType: type });
  }
  assert.deepEqual(validateVisionPayload({ ...image, image_mime_type: "  IMAGE/PNG " }), { mimeType: "image/png" });
  assert.deepEqual(validateVisionPayload({ ...image, image_mime_type: undefined }), { error: "Image MIME type is required", status: 400 });
  assert.deepEqual(validateVisionPayload({ ...image, image_mime_type: 5 }), { error: "Image MIME type is required", status: 400 });
  for (const type of ["image/svg+xml", "application/pdf", "text/html", ""]) {
    assert.deepEqual(validateVisionPayload({ ...image, image_mime_type: type }), { error: "Unsupported image MIME type", status: 400 }, type);
  }
});
