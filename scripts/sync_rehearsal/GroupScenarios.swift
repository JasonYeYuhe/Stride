import Foundation
import SwiftData

// 1.5.1 (RELEASE-1.5.1.md D3 "Sync", Data safety 1 and 2): managing groups across devices, with
// no wire change. The writes are Settings' — recolour (`colorHex` + `touch()`), a one-row move at
// the midpoint of the new neighbours, and delete (members ungrouped and touched, the group
// deleted, the tombstone queued) — mirrored in StoreDevice from the app-only `GroupEditing`.

@MainActor
extension Scenarios {
    private static let green = "#34C759", blue = "#007AFF", purple = "#AF52DE", orange = "#FF9500",
                       teal = "#5AC8FA", red = "#FF3B30"

    private func groupLine(_ group: SyncGroup?) -> String {
        group.map { "\($0.name) \($0.colorHex) \($0.sortOrder)" } ?? "absent"
    }

    private func serverGroup(_ pull: SyncPullResponse, _ id: UUID) -> SyncGroup? {
        pull.groups?.first { SyncReconciler.canonicalID($0.id) == id.uuidString }
    }

    // G1 — recolour, reorder and delete on A arrive on B. A has four groups with members, synced
    // to B. A recolours Body, moves Work from last to between Mind and Body (one row, sortOrder
    // 0.5), and deletes Home. A's push carries exactly those two groups, Home's two members and
    // one tombstone; after B syncs, A, B and the server digest the same (the digest includes
    // `colorHex`), B shows Mind, Work, Body, and Home's members are on B with no group, their
    // records intact.
    func groupRecolourReorderDelete() async throws {
        let account = try Account.create()
        let a = Device131("A", account: account), b = Device131("B", account: account)
        defer { a.remove(); b.remove() }
        func group(_ name: String, _ hex: String, _ order: Double) -> HabitGroup {
            let g = HabitGroup(name: name, colorHex: hex, sortOrder: order)
            a.context.insert(g)
            return g
        }
        let mind = group("Mind", Self.blue, 0), body = group("Body", Self.green, 1)
        let home = group("Home", Self.orange, 2), work = group("Work", Self.red, 3)
        let fixture: [(String, HabitGroup, [Int])] = [
            ("Read", mind, [1, 2]), ("Meditate", mind, [2]), ("Run", body, [1, 3]), ("Stretch", body, []),
            ("Dishes", home, [1, 2, 3]), ("Laundry", home, [4]), ("Email", work, [2]),
        ]
        for (name, g, days) in fixture { a.habit(name, days: days).groupId = g.id }
        a.habit("Water", days: [1])
        try a.save()
        guard isSynced(await a.sync()), isSynced(await b.sync()) else { throw Missing(description: "the first syncs") }
        let before = try b.counts()
        let seeded = (a: try a.digest(), b: try b.digest())
        report.check("four groups with seven members on A arrive on B",
                     seeded.a == seeded.b && seeded.b.groups.count == 4 && before.habits == 8 && before.records == 11,
                     "A \(seeded.a.summary), B \(seeded.b.summary)")

        let homeID = home.id
        let homeMembers = Set(try a.habits().filter { $0.groupId == homeID }.map(\.id))
        try a.editGroup(body, colorHex: Self.purple)
        try a.moveGroup(from: 3, to: 1)      // Work: Mind 0 | Work 0.5 | Body 1 | Home 2
        try a.deleteGroup(home)
        let mark = a.transport.mark()
        let synced = await a.sync()
        let pushed = totalPushed(a.transport.since(mark))
        report.check("A pushes the recoloured and the moved group, Home's two members and one tombstone, nothing else",
                     isSynced(synced) && pushed.groups == 2 && pushed.habits == 2 && pushed.entries == 0
                        && pushed.deletions == 1,
                     "\(describe(synced)), pushed \(pushed), Work's sortOrder \(work.sortOrder)")

        let bSynced = await b.sync()
        let server = try await serverSnapshot(account)
        let dA = try a.digest(), dB = try b.digest(), dServer = StoreDigest(pull: server)
        report.check("A, B and the server digest the same, colorHex included",
                     isSynced(bSynced) && dA == dB && dB == dServer && dB.groups.count == 3,
                     "\(describe(bSynced)); A \(dA.summary), B \(dB.summary), server \(dServer.summary)"
                        + (dB.difference(from: dA).map { "; B vs A: \($0)" } ?? "")
                        + (dB.difference(from: dServer).map { "; B vs server: \($0)" } ?? ""))

        let bGroups = try b.context.fetch(FetchDescriptor<HabitGroup>())
        let bBody = bGroups.first { $0.id == body.id }?.colorHex
        let serverBody = serverGroup(server, body.id)
        report.check("the recolour arrived: Body is purple on B and on the server (data safety 2)",
                     bBody == Self.purple && serverBody?.colorHex == Self.purple,
                     "B \(bBody ?? "absent"), server \(groupLine(serverBody))")

        let bOrder = try b.groupsInOrder(), aOrder = try a.groupsInOrder()
        report.check("the reorder arrived: B shows Mind, Work, Body, Work at 0.5, as A does (data safety 2)",
                     bOrder.map(\.name) == ["Mind", "Work", "Body"] && aOrder.map(\.name) == bOrder.map(\.name)
                        && bOrder.first { $0.id == work.id }?.sortOrder == 0.5
                        && serverGroup(server, work.id)?.sortOrder == 0.5,
                     "B \(bOrder.map { "\($0.name) \($0.sortOrder)" }), A \(aOrder.map(\.name)), server Work \(groupLine(serverGroup(server, work.id)))")

        let bHome = try b.habits().filter { homeMembers.contains($0.id) }
        let serverHome = server.habits.filter { h in homeMembers.contains { $0.uuidString == SyncReconciler.canonicalID(h.id) } }
        // A full pull lists no tombstones (`deletedGroupIds` is empty), so "gone" is its absence.
        let homeGone = !bGroups.contains { $0.id == homeID } && serverGroup(server, homeID) == nil
        let after = try b.counts()
        report.check("the delete arrived: Home is gone, Dishes and Laundry are on B and the server with no group, records kept (data safety 1)",
                     homeGone && bHome.count == 2 && bHome.allSatisfy { $0.groupId == nil && !$0.isArchived }
                        && bHome.map(\.records.count).sorted() == [1, 3]
                        && serverHome.count == 2 && serverHome.allSatisfy { $0.groupId == nil }
                        && after == before,
                     "Home gone \(homeGone); B \(bHome.map { "\($0.name) group \($0.groupId.map { String($0.uuidString.prefix(8)) } ?? "none") \($0.records.count)r" }); "
                        + "server \(serverHome.map { "\($0.name) group \($0.groupId ?? "none")" }); B \(after.habits)h/\(after.records)r")

        let calm = try settled(a, b), pendingA = try a.pendingCount(), pendingB = try b.pendingCount()
        report.check("both devices settled: nothing pending, no queued tombstone, nothing archived", calm,
                     "A pending \(pendingA), B pending \(pendingB), A queue \(a.queue.pending().count)")
    }

    // G2 — whole-row last-write-wins (D3: no field-level merge without a wire change). B recolours
    // Health while offline; A renames it a moment later. The wire carries a group as one row
    // (name, colorHex, sortOrder, one stamp), so the later edit's whole row wins on every device
    // and the earlier edit is lost entirely: the rename survives with A's OLD colour, and B's
    // recolour is gone, whichever device pushes first. Round 1: the older edit (B's) reaches the
    // server first and is overwritten by the newer row. Round 2: the newer edit (A's) is there
    // first; B's older push changes nothing on the server (sync.js stores a group only when its
    // `client_updated_at` is not older, and re-feeds the stored row) and B takes the winner back.
    func groupWholeRowLastWriteWins() async throws {
        let account = try Account.create()
        let a = Device131("A", account: account), b = Device131("B", account: account)
        defer { a.remove(); b.remove() }
        let health = HabitGroup(name: "Health", colorHex: Self.green, sortOrder: 0)
        a.context.insert(health)
        a.habit("Run").groupId = health.id
        try a.save()
        guard isSynced(await a.sync()), isSynced(await b.sync()) else { throw Missing(description: "the first syncs") }
        let bHealth = try unwrap(try b.context.fetch(FetchDescriptor<HabitGroup>()).first { $0.id == health.id }, "B has Health")

        func state() async throws -> (a: String, b: String, server: String) {
            let s = serverGroup(try await serverSnapshot(account), health.id)
            return ("\(health.name) \(health.colorHex)", "\(bHealth.name) \(bHealth.colorHex)",
                    s.map { "\($0.name) \($0.colorHex)" } ?? "absent")
        }

        // Round 1: B's older recolour is pushed first, A's newer rename second.
        try b.editGroup(bHealth, colorHex: Self.blue)
        try await Task.sleep(nanoseconds: 5_000_000)
        try a.editGroup(health, name: "Fitness")
        let r1 = [await b.sync(), await a.sync(), await b.sync()]
        let s1 = try await state()
        let calm1 = try settled(a, b)
        report.check("offline recolour on B, later rename on A, B pushed first: only the rename survives, with A's old colour, on A, B and the server",
                     r1.allSatisfy(isSynced) && s1.a == "Fitness \(Self.green)" && s1.b == s1.a && s1.server == s1.a && calm1,
                     "A \(s1.a), B \(s1.b), server \(s1.server); B's \(Self.blue) lost; settled \(calm1)")

        // Round 2: A's newer rename is pushed first, B's older recolour second.
        try b.editGroup(bHealth, colorHex: Self.teal)
        try await Task.sleep(nanoseconds: 5_000_000)
        try a.editGroup(health, name: "Training")
        let r2 = [await a.sync(), await b.sync(), await a.sync()]
        let s2 = try await state()
        let calm2 = try settled(a, b)
        report.check("the same with A pushed first: B's older recolour changes nothing on the server and B takes the rename back",
                     r2.allSatisfy(isSynced) && s2.a == "Training \(Self.green)" && s2.b == s2.a && s2.server == s2.a && calm2,
                     "A \(s2.a), B \(s2.b), server \(s2.server); B's \(Self.teal) lost; settled \(calm2)")
    }
}
