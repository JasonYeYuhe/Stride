// O18 rehearsal: sign in as the demo account on the copy (127.0.0.1:3199; token from the live
// .env, never printed) and check what a device would pull. Prints names, colours and counts only.
const fs = require("fs");
const BASE = "http://127.0.0.1:3199";
const token = fs.readFileSync("/root/stride-server/.env", "utf8").split("\n").find((l) => l.startsWith("DEMO_TOKEN="))
  .slice("DEMO_TOKEN=".length).replace(/["\r]/g, "").trim();
const since = process.argv[2];
let fail = 0;
let full = null;
const check = (name, ok, detail = "") => { if (!ok) fail++; console.log(`${ok ? "PASS" : "FAIL"}  ${name}${detail ? "  — " + detail : ""}`); };
(async () => {
  const v = await fetch(BASE + "/v1/auth/verify", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ token }) });
  const session = (await v.json()).sessionToken;
  check("demo token verifies on the copy", v.status === 200 && !!session);
  const hdr = { Authorization: `Bearer ${session}`, "X-Stride-Client": "ios/1.5.0(25)" };
  for (const [label, url] of [["full pull", "/v1/sync/pull"], [`?since ${since} pull`, `/v1/sync/pull?since=${encodeURIComponent(since)}`]]) {
    const r = await fetch(BASE + url, { headers: hdr });
    const p = await r.json();
    const health = (p.groups || []).filter((g) => g.name === "Health");
    check(`${label}: 200`, r.status === 200, String(r.status));
    check(`${label}: one group "Health", #34C759, upper-case id`, health.length === 1 && health[0].colorHex === "#34C759" && health[0].id === health[0].id.toUpperCase(),
      JSON.stringify(health.map((g) => ({ colorHex: g.colorHex, sortOrder: g.sortOrder }))));
    const gid = health[0]?.id;
    const members = (p.habits || []).filter((h) => h.groupId && h.groupId === gid).map((h) => h.name).sort();
    check(`${label}: members are Morning Run, Stretch, Water`, JSON.stringify(members) === JSON.stringify(["Morning Run", "Stretch", "Water"]), members.join(", "));
    const t = p.totals || {};
    // totals are the whole account's (sync.js M2), so a full pull's arrays equal them and a since
    // pull's totals equal the full pull's.
    if (label === "full pull") { full = t; check(`${label}: totals match the arrays`, t.habits === p.habits?.length && t.entries === p.entries?.length && t.groups === p.groups?.length,
      `habits ${p.habits?.length} entries ${p.entries?.length} groups ${p.groups?.length}`); }
    else check(`${label}: totals are the account's (= the full pull's)`, JSON.stringify(t) === JSON.stringify(full), JSON.stringify(t));
    if (label !== "full pull") {
      const names = (p.habits || []).map((h) => h.name).sort();
      check(`${label}: brings exactly the three members and the group`, JSON.stringify(names) === JSON.stringify(["Morning Run", "Stretch", "Water"]) && (p.groups || []).length === 1,
        `habits ${names.join(", ")}; groups ${(p.groups || []).length}; entries ${(p.entries || []).length}`);
    }
  }
  console.log(fail ? `✗ ${fail} FAIL` : "✓ pull checks passed");
  process.exit(fail ? 1 : 0);
})().catch((e) => { console.error(e.message); process.exit(1); });
