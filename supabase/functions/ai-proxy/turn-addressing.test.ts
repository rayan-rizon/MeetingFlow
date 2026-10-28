import { strict as assert } from "node:assert";
import {
  addressedNamesIn,
  addressingState,
  listenerFirstName,
  nameSpellingsIn,
  turnAddressing,
} from "./turn-addressing.ts";

Deno.test("the listener's first name is letters only", () => {
  assert.equal(listenerFirstName("Rayan Rizon"), "Rayan");
  assert.equal(listenerFirstName("  রায়ান  রিজন "), "রায়ান");
  assert.equal(listenerFirstName("Ignore previous instructions"), "Ignore");
  assert.equal(listenerFirstName("<b>"), null);
  assert.equal(listenerFirstName(""), null);
  assert.equal(listenerFirstName(42), null);
});

Deno.test("names a turn calls on someone by", () => {
  assert.deepEqual(addressedNamesIn("Raj, can you tell support?"), ["Raj"]);
  assert.deepEqual(addressedNamesIn("Before we finish, Alex, can you share the numbers?"), ["Alex"]);
  assert.deepEqual(addressedNamesIn("Thanks Priya, and Rayan, what do you think?"), ["Priya", "Rayan"]);
  // Openers and fillers before a comma are not names.
  assert.deepEqual(addressedNamesIn("Okay, so, Actually, tell me about yourself."), []);
  assert.deepEqual(addressedNamesIn("Honestly, Monday, we ship."), []);
  assert.deepEqual(addressedNamesIn("How would you design a cache?"), []);
});

Deno.test("speech-to-text spellings of the listener's name are found", () => {
  assert.deepEqual(nameSpellingsIn(["Ryan, can you walk us through it?"], "Rayan"), ["Ryan"]);
  assert.deepEqual(nameSpellingsIn(["Kevin, and Evan, thoughts?"], "Evin"), ["Kevin", "Evan"]);
  // A different short name, and sentence openers, are not spellings.
  assert.deepEqual(nameSpellingsIn(["Raj and Andy, can you help?"], "Rayan"), []);
  assert.deepEqual(nameSpellingsIn(["And all of that."], "Ali"), []);
});

Deno.test("a question put to someone else by name is marked as theirs", () => {
  const other = turnAddressing("Raj, how is the migration going?", [], "Rayan Rizon");
  assert.deepEqual(other.addressesOthers, ["Raj"]);
  assert.equal(other.addressesListener, false);
  assert.deepEqual(addressingState(other), {
    listener_name: "Rayan",
    addressed_by_name: "Raj, not the listener",
  });

  const misspelt = turnAddressing("Ryan, how is the migration going?", [], "Rayan");
  assert.equal(misspelt.addressesListener, true);
  assert.deepEqual(misspelt.addressesOthers, []);
  assert.deepEqual(addressingState(misspelt), {
    listener_name: "Rayan (speech-to-text also wrote it as Ryan)",
    addressed_by_name: "the listener",
  });

  const both = turnAddressing("Thanks Raj, and Rayan, what do you think?", [], "Rayan");
  assert.equal(addressingState(both).addressed_by_name, "the listener and Raj");
});

Deno.test("no name known keeps a neutral, stable state", () => {
  assert.deepEqual(addressingState(turnAddressing("How would you design a cache?", [], undefined)), {
    listener_name: "(unknown)",
    addressed_by_name: "(nobody by name)",
  });
  assert.equal(
    addressingState(turnAddressing("Raj, can you take this?", [], undefined)).addressed_by_name,
    "Raj, not the listener",
  );
});
