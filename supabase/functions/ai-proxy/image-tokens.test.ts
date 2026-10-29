import { strict as assert } from "node:assert";
import { DEFAULT_IMAGE_TOKENS, estimateImageTokens, imagePixelSize } from "./image-tokens.ts";

function base64(bytes: number[]): string {
  return btoa(String.fromCharCode(...bytes));
}

/** SOI, an APP0 and an ICC-sized APP2 segment, a DHT, then SOF2 with the size. */
function jpeg(width: number, height: number): string {
  const app0 = [0xff, 0xe0, 0x00, 0x10, ...new Array(14).fill(0)];
  const iccLength = 3_000;
  const app2 = [0xff, 0xe2, iccLength >> 8, iccLength & 0xff, ...new Array(iccLength - 2).fill(0x41)];
  const dht = [0xff, 0xc4, 0x00, 0x04, 0x00, 0x00];
  const sof = [0xff, 0xc2, 0x00, 0x11, 0x08, height >> 8, height & 0xff, width >> 8, width & 0xff, 0x03];
  return base64([0xff, 0xd8, ...app0, ...app2, ...dht, ...sof, ...new Array(64).fill(0)]);
}

function png(width: number, height: number): string {
  const be = (value: number) => [value >>> 24, (value >> 16) & 0xff, (value >> 8) & 0xff, value & 0xff];
  return base64([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, ...be(width), ...be(height), 8, 2, 0, 0, 0]);
}

Deno.test("reads the frame size past APP and DHT segments, and from PNG IHDR", () => {
  assert.deepEqual(imagePixelSize(jpeg(2048, 1280)), { width: 2048, height: 1280 });
  assert.deepEqual(imagePixelSize(png(1600, 4200)), { width: 1600, height: 4200 });
});

Deno.test("a 2048px capture reserves for its pixels; the old 1280px size keeps the old floor", () => {
  // 2048×1280 / 750 — at or above the 3,551 and 3,315 inputs measured live.
  assert.equal(estimateImageTokens(jpeg(2048, 1280)), 3_496);
  assert.equal(estimateImageTokens(jpeg(1280, 800)), DEFAULT_IMAGE_TOKENS);
});

Deno.test("anything unreadable falls back to the fixed allowance", () => {
  for (const value of [undefined, 42, "", "not base64 !!", base64([0xff, 0xd8, 0xff]), base64([1, 2, 3, 4, 5])]) {
    assert.equal(estimateImageTokens(value), DEFAULT_IMAGE_TOKENS);
  }
});
