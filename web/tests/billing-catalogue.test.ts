import assert from "node:assert/strict";
import { test } from "node:test";
import { annualTotalCents, annualMonthlyCents } from "../lib/plans";
test("published annual amount remains exact when monthly pricing changes", () => {
  assert.equal(annualTotalCents(1799, 18001), 18001);
  assert.equal(annualMonthlyCents(1799, 18001), 1500);
  assert.equal(annualTotalCents(0, 0), 0);
  assert.equal(annualTotalCents(1499), 14999); // Offline legacy catalogue.
});

import { usdInputToCents, centsToUsdInput } from "../lib/usd-input";
test("admin dollar amounts convert to exact cents and back", () => {
  for (const [dollars, cents] of [["14.99",1499],["149.99",14999],["4.99",499],["0",0],["0.29",29],["19.9",1990],[" 14.99 ",1499],["21474836.47",2147483647]] as const) {
    assert.equal(usdInputToCents(dollars), cents);
    assert.equal(usdInputToCents(centsToUsdInput(cents)), cents);
  }
  assert.equal(centsToUsdInput(1499), "14.99");
  assert.equal(centsToUsdInput(0), "0.00");
  for (const input of ["", "-1", "14.999", "1e3", "14,99", "NaN", "Infinity", "21474836.48"]) assert.equal(usdInputToCents(input), null, input);
});
