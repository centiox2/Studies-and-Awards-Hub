// Words that could become commands: looked for in all of the app's code.
// What is found must be in `allowed`, each with why it is safe. Run with
// node (or deno -A); it is part of Checks.
import { readdirSync, readFileSync } from "node:fs";

const files = (folder, end) =>
  readdirSync(folder, { recursive: true }).map((f) => `${folder}/${String(f).replaceAll("\\", "/")}`)
    .filter((f) => f.endsWith(end) && !f.includes("node_modules"));
const read = (f) => readFileSync(f, "utf8").replaceAll("\r\n", "\n");

// [what it is, which files, what to look for]
const rules = [
  ["SQL with words put into it: give them as parameters (?)", files("lib", ".dart"),
    /\b(?:execute|select|prepare|rawQuery|customSelect|customStatement)\(\s*(?:r?'(?:[^'\\\n]|\\.)*\$|"(?:[^"\\\n]|\\.)*\$|'''(?:(?!''')[\s\S])*?\$|[^;)]{0,80}'\s*\+)/g],
  ["another program started: fixed name, a list of arguments, no shell", files("lib", ".dart"),
    /\bProcess\.(?:run|runSync|start)\(|runInShell:\s*true/g],
  ["an address opened without openOutside", files("lib", ".dart"), /\blaunchUrl(?:String)?\(/g],
  ["a page shown inside the app", files("lib", ".dart"), /\b(?:WebView\w*|HtmlElementView|innerHTML|setInnerHtml)\b/g],
  ["code made from words", files("supabase/functions", ".ts"), /\beval\(|new Function\(|Deno\.(?:Command|run)\b|from\s+["']https?:/g],
  ["SQL made from words: format with %I and %L, or using", files("supabase/migrations", ".sql"),
    /\bexecute\s+(?!format\s*\(|procedure\b|function\b|on\b|all\b|immediate\b)[^;\n]{0,160}/gi],
  ["%s in SQL made from words", files("supabase/migrations", ".sql"),
    /\bexecute\s+format\s*\((?!\s*'(?:revoke all|grant execute) on function %s)(?:(?!;)[\s\S]){0,600}?%s/gi],
];

// file (or its end) → [how many, why that's safe].
const allowed = JSON.parse(readFileSync("tool/injection_allowed.json", "utf8"));

const found = {};
for (const [what, where, look] of rules) {
  for (const f of where) {
    const text = read(f).replace(/^\s*(?:\/\/|--).*$/gm, "");
    const hits = [...text.matchAll(look)].map((m) => m[0].replace(/\s+/g, " ").slice(0, 110));
    if (hits.length) (found[`${f} | ${what}`] ??= []).push(...hits);
  }
}
if (process.argv.includes("--list")) {
  for (const [k, v] of Object.entries(found)) process.stdout.write(`${k} ${v.length}\n    ${v.join("\n    ")}\n`);
  process.exit(0);
}
let bad = 0;
for (const [k, hits] of Object.entries(found)) {
  const [n = 0] = allowed[k] ?? [];
  if (hits.length <= n) continue;
  bad++;
  console.error(`${k}\n  ${hits.length} found, ${n} looked at before:\n    ${hits.join("\n    ")}`);
}
if (bad) {
  console.error("\nMake it safe; or, when it is, say why in tool/injection_allowed.json.");
  process.exit(1);
}
console.log("No words that could become commands.");
