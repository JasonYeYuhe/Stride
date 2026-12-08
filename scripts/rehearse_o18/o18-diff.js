// O18 rehearsal helper, run on the host inside the copy's dir. Prints table names, row ids and
// column NAMES only, never values (production data).
//   node o18-diff.js snap <file>      write a snapshot of every table of ./stride.db
//   node o18-diff.js diff <file>      compare ./stride.db with that snapshot
const fs = require("fs");
const path = require("path");
const Database = require("better-sqlite3");
const db = new Database(path.join(__dirname, "stride.db"), { readonly: true });
const tables = db.prepare("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'").all().map((r) => r.name);
function snap() {
  const out = {};
  for (const t of tables) {
    const rows = db.prepare(`SELECT rowid AS __rowid, * FROM "${t}"`).all();
    out[t] = Object.fromEntries(rows.map((r) => [String(r.__rowid), r]));
  }
  return out;
}
const [mode, file] = process.argv.slice(2);
if (mode === "snap") { fs.writeFileSync(file, JSON.stringify(snap())); console.log(`snapshot: ${tables.length} tables`); process.exit(0); }
const before = JSON.parse(fs.readFileSync(file, "utf8"));
const after = snap();
let changed = 0;
for (const t of tables) {
  const b = before[t] || {}, a = after[t] || {};
  const lines = [];
  for (const k of Object.keys(a)) {
    if (!(k in b)) { lines.push(`  + row ${a[k].id ?? k}`); continue; }
    const cols = Object.keys(a[k]).filter((c) => JSON.stringify(a[k][c]) !== JSON.stringify(b[k][c]));
    if (cols.length) lines.push(`  ~ row ${a[k].id ?? k}: ${cols.join(", ")}`);
  }
  for (const k of Object.keys(b)) if (!(k in a)) lines.push(`  - row ${b[k].id ?? k}`);
  if (lines.length) { console.log(`${t}: ${lines.length} row(s)`); console.log(lines.join("\n")); changed += lines.length; }
}
console.log(`total rows changed: ${changed}`);
