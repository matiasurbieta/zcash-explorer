// Runs test/fixtures/search_samples.json through app.js's copy of
// SearchController.classify/1 (the lines between its "classify" marks).
// `mix test` checks the same file against the server's classify/1 and compares
// the two sets of patterns; this is the half that needs a JS runtime. It is
// not part of the build:
//
//   node scripts/search-classify-check.mjs
import { readFileSync } from "node:fs";

const root = new URL("..", import.meta.url);
const js = readFileSync(new URL("priv/static/js/app.js", root), "utf8").split(/\/\/ classify:(?:start|end)/)[1];
const classify = new Function(js + "return classify;")();
const samples = JSON.parse(readFileSync(new URL("test/fixtures/search_samples.json", root), "utf8"));
const wrong = samples.filter(([q, type]) => classify(q) !== type);
for (const [q, type] of wrong) console.error(`${JSON.stringify(q)}: expected ${type}, got ${classify(q)}`);
console.log(`${samples.length - wrong.length} of ${samples.length} samples classified as the server does`);
process.exit(wrong.length ? 1 : 0);
