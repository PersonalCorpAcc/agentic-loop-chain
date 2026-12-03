import assert from "node:assert/strict";
import { test } from "node:test";

import { format, parse } from "../src/duration.mjs";

test("parses each unit", () => {
  assert.equal(parse("30s"), 30_000);
  assert.equal(parse("5m"), 300_000);
  assert.equal(parse("2h"), 7_200_000);
  assert.equal(parse("1d"), 86_400_000);
  assert.equal(parse("2w"), 1_209_600_000);
});

test("refuses anything else", () => {
  assert.equal(parse("5"), null);
  assert.equal(parse("0m"), null);
  assert.equal(parse("5 m"), null);
  assert.equal(parse("1x"), null);
});

test("accepts durations up to a year", () => {
  assert.equal(parse("52w"), 31_449_600_000);
  assert.equal(parse("364d"), 31_449_600_000);
  assert.equal(parse("1d"), 86_400_000);
});

test("refuses durations longer than a year", () => {
  assert.equal(parse("53w"), null);
  assert.equal(parse("400d"), null);
  assert.equal(parse("600w"), null);
});

test("formats in the largest unit that divides exactly", () => {
  assert.equal(format(300_000), "5m");
  assert.equal(format(90_000), "90s");
  assert.equal(format(86_400_000), "1d");
  assert.equal(format(1_209_600_000), "2w");
});

test("prefers weeks over days when a value divides exactly", () => {
  assert.equal(format(parse("14d")), "2w");
  assert.equal(format(parse("10d")), "10d");
  assert.equal(format(parse("364d")), "52w");
});

test("round-trips everything it parses", () => {
  // 364d shares its millisecond value with 52w, so it is not included here: format already
  // prefers the larger unit when both divide exactly (see "prefers weeks over days" above),
  // the same way it already preferred 2w over 14d before this change.
  for (const value of ["45s", "5m", "90m", "2h", "3d", "2w", "52w"]) assert.equal(format(parse(value)), value);
});
