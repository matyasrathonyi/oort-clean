// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The core's report types have no public initialisers; they are made from their Codable form here, then filled in.
// Pure data: nothing in this file reads or writes a file.

import Foundation
import OortCleanCore

enum Make {
    private static func decode<T: Decodable>(_ json: String) -> T {
        // The JSON is fixed text in this file; a test decodes every one of them.
        try! JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    static func identity(_ path: String, bytes: Int64, directory: Bool = true) -> ItemIdentity {
        ItemIdentity(device: 1, inode: stableHash(path), type: directory ? .directory : .file, size: bytes, mtimeNanos: 0)
    }

    static func stableHash(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        return h
    }

    static func junkItem(rule: String, path: String, bytes: Int64, ticked: Bool, blockers: [Finding] = [], cautions: [Finding] = []) -> JunkItem {
        var i: JunkItem = decode(#"{"ruleId":"","path":"","identity":{"device":1,"inode":1,"type":"directory","size":0,"mtimeNanos":0},"allocated":0,"blockers":[],"cautions":[],"ticked":false}"#)
        i.ruleId = rule; i.path = path; i.identity = identity(path, bytes: bytes); i.allocated = bytes
        i.blockers = blockers; i.cautions = cautions; i.ticked = ticked && blockers.isEmpty && cautions.isEmpty
        return i
    }

    static func junkCommand(rule: String, executable: String, arguments: [String], folderBytes: Int64, ticked: Bool) -> JunkCommand {
        var c: JunkCommand = decode(#"{"ruleId":"","executable":"","arguments":[],"blockers":[],"ticked":false}"#)
        c.ruleId = rule; c.executable = executable; c.arguments = arguments; c.folderBytes = folderBytes; c.ticked = ticked
        return c
    }

    static func junkGroup(_ r: DummyRule, items: [JunkItem], command: JunkCommand?, refused: [String]) -> JunkGroup {
        var g: JunkGroup = decode(#"{"ruleId":"","group":"","title":"","what":"","whyItRebuilds":"","mustBeClosed":[],"tickedByDefault":false,"items":[],"allocated":0,"tickedAllocated":0,"refused":[]}"#)
        g.ruleId = r.id; g.group = r.group; g.title = r.title; g.what = r.what; g.whyItRebuilds = r.why
        g.mustBeClosed = r.mustBeClosed; g.tickedByDefault = r.tickedByDefault; g.items = items; g.command = command
        g.allocated = items.reduce(0) { $0 + $1.allocated }
        g.tickedAllocated = items.filter(\.ticked).reduce(0) { $0 + $1.allocated }
        g.refused = refused
        return g
    }

    static func junkReport(home: String, groups: [JunkGroup]) -> JunkReport {
        var r: JunkReport = decode(#"{"rulesVersion":"","denyListVersion":"","home":"","groups":[],"allocated":0,"tickedAllocated":0}"#)
        r.rulesVersion = DummyDisk.rulesVersion; r.denyListVersion = "dummy"; r.home = home; r.groups = groups
        r.allocated = groups.reduce(0) { $0 + $1.allocated }
        r.tickedAllocated = groups.reduce(0) { $0 + $1.tickedAllocated }
        return r
    }

    static func outcome(rule: String, path: String, status: OutcomeStatus, bytes: Int64, reasons: [Finding] = []) -> ItemOutcome {
        var o: ItemOutcome = decode(#"{"ruleId":"","path":"","status":"moved","reasons":[],"allocated":0}"#)
        o.ruleId = rule; o.path = path; o.status = status; o.allocated = bytes; o.reasons = reasons
        return o
    }

    static func commandOutcome(_ c: PlanCommand, status: OutcomeStatus, reasons: [Finding] = []) -> CommandOutcome {
        var o: CommandOutcome = decode(#"{"ruleId":"","executable":"","arguments":[],"status":"ran","reasons":[]}"#)
        o.ruleId = c.ruleId; o.executable = c.executable; o.arguments = c.arguments; o.status = status; o.reasons = reasons
        o.exitStatus = status == .ran ? 0 : nil
        return o
    }

    static func report(planId: String, items: [ItemOutcome], commands: [CommandOutcome] = [], holding: String?,
                       before: Int64, after: Int64) -> RemovalReport {
        var r: RemovalReport = decode(#"{"mode":"remove","planId":"","items":[],"commands":[]}"#)
        r.planId = planId; r.items = items; r.commands = commands; r.holdingFolder = holding
        r.receiptPath = holding.map { $0 + "/receipt.json" }
        r.availableBefore = before; r.availableAfter = after
        return r
    }

    static func receipt(id: String, createdAt: Date, keepUntil: Date, entries: [ReceiptEntry], freed: Bool) -> Receipt {
        var r: Receipt = decode(#"{"schemaVersion":1,"cleanId":"","planId":"","createdAt":0,"keepUntil":0,"entries":[],"freed":false}"#)
        r.cleanId = id; r.planId = id; r.createdAt = createdAt; r.keepUntil = keepUntil; r.entries = entries; r.freed = freed
        return r
    }

    static func receiptEntry(rule: String, path: String, heldName: String, bytes: Int64, putBack: Bool) -> ReceiptEntry {
        var e: ReceiptEntry = decode(#"{"ruleId":"","originalPath":"","parentDevice":1,"parentInode":1,"heldName":"","identity":{"device":1,"inode":1,"type":"directory","size":0,"mtimeNanos":0},"allocated":0,"putBack":false}"#)
        e.ruleId = rule; e.originalPath = path; e.heldName = heldName; e.identity = identity(path, bytes: bytes)
        e.allocated = bytes; e.putBack = putBack
        return e
    }

    static func overview(volume: VolumeFacts, used: Int64, named: Int64, parts: [OverviewPart], fullDiskAccessParts: [OverviewPart],
                         adminParts: [OverviewPart], refused: Int, scanSeconds: Double) -> Overview {
        var o: Overview = decode(#"{"volume":{"mountPoint":"/","fileSystem":"apfs","device":1,"totalCapacity":0,"available":0},"snapshots":{"readable":true,"names":[],"note":""},"used":0,"named":0,"remainder":0,"remainderLabel":"","namedExceedsUsed":false,"bands":[],"scanRoot":"/","refusedFolders":0,"scanSeconds":0,"storageSettingsNote":""}"#)
        let band: OverviewBand = decode(#"{"kind":"namedWithoutPermission","title":"","parts":[],"note":""}"#)
        o.volume = volume
        o.snapshots.note = "No local snapshots."
        o.used = used; o.named = named; o.remainder = max(0, used - named)
        o.remainderLabel = "Not named by this scan. It holds the last three bands. Their split is not visible without more access, and part of it no app can see."
        o.refusedFolders = refused
        o.scanSeconds = scanSeconds
        o.storageSettingsNote = "Storage settings computes System Data privately as what is left over. These numbers will not match it, and oort clean does not claim they do."
        var b0 = band, b1 = band, b2 = band, b3 = band
        b0.kind = .namedWithoutPermission; b0.title = "Named with no permission"; b0.bytes = named; b0.parts = parts
        b0.note = "Allocated bytes. A hard link and a clone are counted once."
        b1.kind = .namedWithFullDiskAccess; b1.title = "Named with Full Disk Access"; b1.parts = fullDiskAccessParts
        b1.note = "Without Full Disk Access these sizes cannot be read. They are inside the remainder."
        b2.kind = .namedWithAdministrator; b2.title = "Named only with an administrator's approval"; b2.parts = adminParts
        b2.note = "Only root can read these. They are inside the remainder."
        b3.kind = .notVisibleToAnyApp; b3.title = "macOS reports this and no app can see inside"
        b3.note = "APFS metadata, space macOS attributes privately, and files that changed during the scan. It is inside the remainder."
        o.bands = [b0, b1, b2, b3]
        return o
    }

    /// An empty rule set: the dummy report carries its own titles, and a plan needs no rule text.
    static func rules() -> RuleSet {
        decode(#"{"schemaVersion":1,"rulesVersion":"dummy","rules":[]}"#)
    }
}
