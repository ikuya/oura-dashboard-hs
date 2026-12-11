import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { HELP } from "../../static/help.js";

const html = readFileSync(new URL("../../static/index.html", import.meta.url), "utf8");
const cards = [...html.matchAll(/<div class="chart-card([^"]*)"([^>]*)>/g)];
const keyOf = (attrs) => attrs.match(/data-help="([^"]+)"/)?.[1];

test("every chart card has a help entry, except the advice calendar", () => {
  const missing = cards
    .filter(([, classes]) => !classes.includes("calendar-card"))
    .filter(([, , attrs]) => !HELP[keyOf(attrs)]);
  assert.deepEqual(missing.map((m) => m[0]), []);
});

test("every help entry belongs to a card, and no two cards share one", () => {
  const keys = cards.map(([, , attrs]) => keyOf(attrs)).filter(Boolean);
  assert.equal(new Set(keys).size, keys.length);
  assert.deepEqual(Object.keys(HELP).filter((k) => !keys.includes(k)), []);
});

test("every entry says what the value is and how to read it", () => {
  for (const [key, entry] of Object.entries(HELP)) {
    assert.ok(entry.title, `${key} has a title`);
    assert.ok(entry.what, `${key} says what the value is`);
    assert.ok(Array.isArray(entry.read) && entry.read.length > 0, `${key} says how to read it`);
    for (const line of [entry.what, ...entry.read, ...(entry.note ?? [])]) {
      assert.equal(typeof line, "string", key);
    }
  }
});

test("an entry's title is its card's heading", () => {
  const decode = (s) => s.replaceAll("&amp;", "&");
  for (const [, , attrs] of cards) {
    const key = keyOf(attrs);
    if (!key) continue;
    const heading = html.slice(html.indexOf(`data-help="${key}"`)).match(/<h2>\s*([^<\n]+)/)[1].trim();
    assert.equal(HELP[key].title, decode(heading), key);
  }
});
