import assert from "node:assert/strict";
import { test } from "node:test";
import { creditRunway } from "../lib/credit-runway";

test("runway levels match the macOS and Windows apps", () => {
  assert.equal(creditRunway(120, 120), "normal"); // a full Free month
  assert.equal(creditRunway(55, 120), "low"); // ~12 min left
  assert.equal(creditRunway(25, 120), "critical"); // ~6 min left
  assert.equal(creditRunway(1650, 5500), "normal"); // 70% used, still ~6 h
  assert.equal(creditRunway(1000, 5500), "low");
  assert.equal(creditRunway(200, 5500), "critical");
  assert.equal(creditRunway(0, -1), "normal"); // unlimited
});
