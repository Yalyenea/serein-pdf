// Use the same semantic comparison, printed-font substitutions and thresholds
// as Textglide's tests/latex.test.ts. No JavaScript runs in the app.
import fs from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";
import { execFileSync } from "node:child_process";
import { isDeepStrictEqual } from "node:util";
import assert from "node:assert/strict";

const root = path.resolve(process.env.TEXTGLIDE_DIR);
const suite = path.join(root, "tests/latex");
const manifest = JSON.parse(fs.readFileSync(path.join(root, "bench/papers.json"), "utf8"));
const sets = new Map(manifest.map(({ id, set }) => [id, set]));
const moduleAt = (file) => import(pathToFileURL(path.join(suite, file)).href);
const { printed, readCases, splitMath } = await moduleAt("cases.mjs");
const { scoreDocument, formulaKey, verdict } = await moduleAt("score.mjs");
const { expand, formulasOf, readSource } = await moduleAt("source.mjs");
const { default: katex } = await moduleAt("../../node_modules/katex/dist/katex.mjs");
const target = process.argv[2];
const read = (file) => fs.readFileSync(file, "utf8");
const records = (file) => read(path.join(target, file)).split("\n").filter(Boolean).map(JSON.parse);
const fixtures = records("fixtures.jsonl");
const papers = records("papers.jsonl");
const native = records("native.jsonl");
const whole = new Map(records("whole.jsonl").map((copy) => [copy.file, copy]));
const report = { setups: [], documents: [], papers: [], unscored: [], errors: [], crossPage: [] };
const expressions = (text) => splitMath(text).filter((part) => part.math).map(({ display, tex }) => [display, tex]);
for (const [file, pages] of Map.groupBy(papers, (page) => page.file)) {
  const copy = whole.get(file);
  assert.ok(copy, "Missing whole-document copy of " + file);
  const perPage = pages.flatMap((p) => p.recognized ? expressions(p.text) : []);
  const combined = copy.recognized ? expressions(copy.text) : [];
  report.crossPage.push({ file, pages: copy.pages, recognized: copy.recognized,
    matches: copy.pages === pages.filter((p) => p.coldMS > 0).length &&
      copy.recognized === pages.reduce((sum, p) => sum + p.recognized, 0) && isDeepStrictEqual(perPage, combined) });
}
const cases = new Map(["pdf", "pdf-2", "pdf-3"].map((name) => [
  name, readCases(read(path.join(suite, name.replace("pdf", "formulas") + ".txt"))),
]));

for (const [file, list] of Map.groupBy([...fixtures, ...papers], (row) => row.file)) {
  const dir = path.dirname(path.resolve(file));
  const downloaded = path.basename(file) === "paper.pdf" && fs.existsSync(path.join(dir, "src"));
  const name = downloaded ? path.basename(dir) : path.basename(file, ".pdf");
  const group = path.basename(dir);
  if (path.dirname(dir) === suite && cases.has(group)) {
    const items = cases.get(group);
    assert.equal(list.length, items.length);
    const score = { group, name, pages: list.length, correct: 0, wrong: 0, fallback: 0 };
    for (const page of list) {
      const item = items[page.number - 1];
      const kind = verdict(printed(item.tex, name), page.text);
      score[kind]++;
      if (kind !== "correct") report.errors.push({ file, page: page.number, kind, source: item.source, copied: page.text, issues: page.issues });
    }
    report.setups.push(score);
    continue;
  }
  const example = dir === path.join(suite, "documents");
  let source;
  if (example) {
    source = read(file.replace(/\.pdf$/u, ".tex")).replace(/^[\s\S]*?\\begin\{document\}/u, "").replace(/\\end\{document\}[\s\S]*$/u, "");
  } else {
    const base = path.join(dir, downloaded ? "src" : name);
    const main = fs.existsSync(base) && fs.readdirSync(base).find((tex) =>
      tex.endsWith(".tex") && /^[^%\n]*\\begin\{document\}/mu.test(read(path.join(base, tex))));
    if (!main) {
      console.warn("Timing only, no supported LaTeX source for", file);
      report.unscored.push({ file, reason: "No supported LaTeX source" });
      continue;
    }
    try {
      const expanded = expand(readSource(path.join(base, main)));
      source = formulasOf(expanded);
      // A style's conditionals can consume the entire paper in the limited
      // source expander. Don't count every formula on the page as spurious.
      if (!source.length && !expanded.includes("\\begin{document}")) {
        console.warn("Timing only, source expansion lost the document body", file);
        report.unscored.push({ file, reason: "Source expansion lost the document body" });
        continue;
      }
    } catch (error) {
      console.warn("Timing only, unable to expand source", file, error.message);
      report.unscored.push({ file, reason: error.message });
      continue;
    }
  }
  const copied = example ? list.map((page) => page.text).join("\n\n") : whole.get(file).text;
  const { problems, ...score } = scoreDocument(source, copied);
  const cohort = example ? {} : { set: sets.has(name) ? "arXiv " + sets.get(name) : "Additional" };
  report[example ? "documents" : "papers"].push({ name, ...cohort, pages: list.length, ...score });
  report.errors.push(...problems.map((problem) => ({ file, ...problem })));
}

// Remove annotation/TeX so this also checks MathML reconstruction in isolation.
const examples = [...cases.values()].flat().flatMap((c) => splitMath(c.tex).filter((p) => p.math));
const xml = examples.map(({ tex, display }) => {
  const html = katex.renderToString(tex, { output: "mathml", displayMode: display, strict: false });
  return /<math[\s\S]*<\/math>/u.exec(html)[0].replace(/<annotation[\s\S]*?<\/annotation>/u, "");
});
const output = JSON.parse(execFileSync(path.resolve(target, "math-copy"), ["--mathml"], { input: JSON.stringify(xml) }));
report.mathml = { correct: 0, wrong: 0, fallback: 0 };
examples.forEach(({ tex, display }, i) => {
  if (!output[i]) { report.mathml.fallback++; return; }
  try {
    if (isDeepStrictEqual(formulaKey(tex, display), formulaKey(output[i], display))) { report.mathml.correct++; return; }
  } catch { /* A non-renderable answer is wrong. */ }
  report.mathml.wrong++;
  report.errors.push({ kind: "MathML", source: tex, copied: output[i] });
});

function percentile(values, p) {
  if (!values.length) return null;
  values.sort((a, b) => a - b);
  return +values[Math.floor(values.length * p)].toFixed(3);
}
function timing(rows) {
  const sample = rows.filter((row) => row.coldMS > 0);
  const at = (name, p) => percentile(sample.map((r) => r[name]), p);
  return { pages: rows.length, timed: sample.length, selectionMedianMS: at("selectionMS", 0.5),
    coldMedianMS: at("coldMS", 0.5), coldP95MS: at("coldMS", 0.95),
    repeatMedianMS: at("repeatMS", 0.5), repeatP95MS: at("repeatMS", 0.95) };
}
report.timing = { fixtures: timing(fixtures) };
report.interaction = records("interaction.jsonl");
const interaction = { pages: 0, unavailable: 0, formulas: 0, pointMiss: 0, nativeRangeMismatch: 0, rangeMismatch: 0,
  dragMismatch: 0, reverseMismatch: 0, rectangles: 0, overlaps: 0, incompletePages: 0 };
for (const row of report.interaction) {
  for (const key of Object.keys(interaction)) interaction[key] += row[key];
}
if (papers.length) {
  assert.equal(papers.length, native.length);
  const peak = (list) => +(Math.max(...list.map((row) => row.footprint)) / 1048576).toFixed(2);
  report.timing.papers = { ...timing(papers), peakMiB: peak(papers), nativePeakMiB: peak(native) };
  const files = new Set(papers.map((p) => p.file));
  const clicks = report.interaction.filter((r) => files.has(r.file));
  const hits = clicks.flatMap((r) => r.hitTestMS), indices = clicks.flatMap((r) => r.indexMS);
  report.timing.selection = { pages: hits.length, deferred: clicks.reduce((n, r) => n + r.deferred, 0),
    hitMedianMS: percentile(hits, 0.5), hitP95MS: percentile(hits, 0.95), indexed: indices.length,
    indexMedianMS: percentile(indices, 0.5), indexP95MS: percentile(indices, 0.95) };
}
function totals(name, rows) {
  const total = { name };
  for (const k of Object.keys(rows[0])) {
    if (typeof rows[0][k] === "number") total[k] = rows.reduce((sum, row) => sum + row[k], 0);
  }
  return total;
}
for (const group of ["setups", "documents", "papers"]) {
  const rows = report[group];
  if (!rows.length) continue;
  console.table([...rows, totals("Total", rows)]);
}
if (report.papers.length) {
  report.cohorts = Array.from(Map.groupBy(report.papers, (paper) => paper.set),
    ([name, rows]) => ({ ...totals(name, rows), documents: rows.length }));
  console.table(report.cohorts);
}
console.log("MathML", report.mathml);
report.interactionTotals = interaction;
console.log("Selection round trips", interaction);
console.log("Matching whole-document copies", report.crossPage.filter((r) => r.matches).length, "of", report.crossPage.length);
console.table(report.timing);
fs.writeFileSync(path.join(target, "report.json"), JSON.stringify(report, null, 2) + "\n");
assert.equal(report.setups.length, 18);
assert.equal(report.documents.length, 9);
assert.equal(report.mathml.wrong, 0);
assert.equal(report.mathml.fallback, 0);
for (const result of report.crossPage) assert.ok(result.matches, "Cross-page mismatch in " + result.file);
for (const row of report.interaction.filter((r) => path.resolve(r.file).startsWith(suite + path.sep))) {
  for (const key of ["unavailable", "incompletePages", "overlaps", "pointMiss", "rangeMismatch", "dragMismatch", "reverseMismatch"]) {
    assert.equal(row[key], 0, row.file + " " + key);
  }
}
assert.ok(report.setups.every((s) => !s.wrong));
assert.ok(report.setups.reduce((n, s) => n + s.correct, 0) >= 0.97 * report.setups.reduce((n, s) => n + s.pages, 0));
assert.ok(report.documents.every((s) => !(s.wrong || s.extra || s.style || s.repeated) && s.correct >= 0.9 * s.formulas));
