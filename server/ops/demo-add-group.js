#!/usr/bin/env node
// @ts-check
/**
 * demo-add-group.js — add 1.5.1's demo group "Health" to the App Review demo account, with the
 * demo habits Morning Run, Stretch and Water as its members, and change nothing that is already
 * there (RELEASE-1.5.1.md O18, Q6).
 *
 * Usage (on the host, once, only while no App Review is open — DEPLOY.md; rehearsed on a
 * production copy first):
 *   /usr/bin/node /root/stride-server/ops/demo-add-group.js [--dry-run]
 *
 * What it adds, to demo@stride-review.com:
 *   - the group "Health", green (#34C759: HabitColor.all's first, the colour the app's New Group
 *     gives a first group, and Shared/DemoData.swift's Health), after the account's groups
 *     (`max + 1`, as the app's createGroup), unless a group of that name is already there;
 *   - Morning Run, Stretch and Water in it: each habit's group_id set only while it has none.
 *
 * Why not seed-demo.js. A re-seed signs the reviewer out and re-creates every habit under a new
 * id (seed-demo.js header). This script only INSERTs one group row and fills empty group_ids:
 *   - never a session, token, tombstone, user, check-in or another group, and never a habit
 *     that already has a group_id (another group, or one deleted elsewhere: the app shows it
 *     Ungrouped, but the id is the reviewer's, and left as it is);
 *   - the three habits are the account's live (not archived) habits of those names. If one is
 *     missing, or a name has more than one (a reviewer's template habit beside the demo's), it
 *     says which and adds nothing at all, exit 1;
 *   - idempotent: the group is found by name, and a linked habit is no longer empty, so a second
 *     run changes nothing and still exits 0;
 *   - the new group's id is a new upper-case UUID, like every id the apps send; its created_at,
 *     updated_at and client_updated_at are now, and so are updated_at and client_updated_at of
 *     each habit it links (an edit, as the app's group change is), so the next ?since pull of a
 *     signed-in device brings the group and its members together (routes/sync.js "Two clocks").
 *
 * Opens the database through ../db (WAL: safe with the server running). Required rather than
 * run, it does nothing.
 */

const crypto = require("crypto");
const { DEMO_EMAIL } = require("./demo-topup");

/** The group this script adds. */
const GROUP = { name: "Health", color: "#34C759" };
/** Its members, by name, in the order reported. */
const MEMBERS = ["Morning Run", "Stretch", "Water"];

/**
 * Add GROUP and link MEMBERS in the demo account, as of `now`. Writes nothing when `dryRun`, or
 * when a member is missing or ambiguous (status 1).
 * @param {import('better-sqlite3').Database} db
 * @param {{ now?: Date, dryRun?: boolean }} [opts]
 * @returns {{ status: number, line: string, changes: number }}
 */
function addGroup(db, { now = new Date(), dryRun = false } = {}) {
  const nowIso = now.toISOString();
  const tag = `[demo-add-group] ${nowIso}${dryRun ? " DRY RUN" : ""}`;
  const user = /** @type {{ id: number } | undefined} */ (
    db.prepare("SELECT id FROM users WHERE email = ?").get(DEMO_EMAIL)
  );
  if (!user) return { status: 1, changes: 0, line: `${tag} no ${DEMO_EMAIL} account — run seed-demo.js first` };

  const named = db.prepare("SELECT id, group_id FROM habits WHERE user_id = ? AND name = ? AND is_archived = 0");
  /** @type {{ name: string, id: string, group_id: string | null }[]} */
  const members = [];
  /** @type {string[]} */
  const problems = [];
  for (const name of MEMBERS) {
    const rows = /** @type {{ id: string, group_id: string | null }[]} */ (named.all(user.id, name));
    if (rows.length === 1) members.push({ name, ...rows[0] });
    else problems.push(rows.length === 0 ? `no live habit "${name}"` : `${rows.length} live habits named "${name}"`);
  }
  if (problems.length) return { status: 1, changes: 0, line: `${tag} ${problems.join(", ")} — nothing added` };

  /** @type {string[]} */
  const report = [];
  let changes = 0;
  db.transaction(() => {
    const existing = /** @type {{ id: string } | undefined} */ (db.prepare(
      "SELECT id FROM habit_groups WHERE user_id = ? AND name = ? ORDER BY sort_order, id LIMIT 1"
    ).get(user.id, GROUP.name));
    let groupId = existing?.id;
    if (groupId) {
      report.push(`group ${GROUP.name} already there, left alone`);
    } else {
      groupId = crypto.randomUUID().toUpperCase();
      const { n: sortOrder } = /** @type {{ n: number }} */ (db.prepare(
        "SELECT COALESCE(MAX(sort_order), -1) + 1 AS n FROM habit_groups WHERE user_id = ?"
      ).get(user.id));
      if (!dryRun) {
        db.prepare(`
          INSERT INTO habit_groups (id, user_id, name, color_hex, sort_order, created_at, updated_at, client_updated_at)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        `).run(groupId, user.id, GROUP.name, GROUP.color, sortOrder, nowIso, nowIso, nowIso);
      }
      report.push(`group ${GROUP.name} added (${GROUP.color}, sort order ${sortOrder})`);
      changes++;
    }
    const link = db.prepare(`
      UPDATE habits SET group_id = ?, updated_at = ?, client_updated_at = ?
      WHERE id = ? AND user_id = ? AND (group_id IS NULL OR group_id = '')
    `);
    for (const m of members) {
      if (m.group_id) {
        report.push(m.group_id.toUpperCase() === groupId.toUpperCase()
          ? `${m.name} already in it` : `${m.name} has another group, left alone`);
        continue;
      }
      if (!dryRun) link.run(groupId, nowIso, nowIso, m.id, user.id);
      report.push(`${m.name} linked`);
      changes++;
    }
  })();
  return { status: 0, changes, line: `${tag} ${changes} change(s) — ${report.join(", ")}` };
}

function main() {
  const db = require("../db");
  const result = addGroup(db, { dryRun: process.argv.includes("--dry-run") });
  (result.status === 0 ? console.log : console.error)(result.line);
  return result.status;
}

if (require.main === module) process.exitCode = main();

module.exports = { GROUP, MEMBERS, addGroup };
