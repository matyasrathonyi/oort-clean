// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

/// The proposals folder: files an agent's server writes and the app reads. Untrusted: broken, oversized or forged
/// files are skipped with a reason and never crash, and the app's check accepts only what its own read confirms.
@Suite struct ProposalFiles {
    func store() -> (TempDir, ProposalStore) {
        let t = TempDir()
        let home = t.mkdirs("home")
        let s = ProposalStore(share: AgentShare(home: home))
        try! FileManager.default.createDirectory(atPath: s.folder, withIntermediateDirectories: true)
        return (t, s)
    }

    func good(_ id: String = UUID().uuidString, path: String = "/Users/x/Movies/a.mov") -> Proposal {
        Proposal(id: id, createdAt: Date(), kind: .files, client: .init(name: "c", version: nil), note: "n",
                 items: [.init(id: "f-0123456789abcdef", ruleId: "own-files", path: path, allocated: 1, frees: 1)])
    }

    func put(_ s: ProposalStore, _ name: String, _ data: Data) { FileManager.default.createFile(atPath: s.folder + "/" + name, contents: data) }

    @Test func aGoodProposalRoundTrips() throws {
        let (t, s) = store(); defer { withExtendedLifetime(t) {} }
        let p = good()
        try s.write(p)
        let (ps, skipped) = s.load()
        #expect(ps.map(\.id) == [p.id] && ps.first?.items == p.items && skipped.isEmpty)
        #expect(s.state(p.id)?.state == "waiting")
    }

    @Test func brokenFilesAreSkippedNeverTrusted() throws {
        let (t, s) = store(); defer { withExtendedLifetime(t) {} }
        let enc = ProposalStore.encoder()
        let ok = good()
        let okData = try enc.encode(ok)
        // Truncated, garbage, empty, wrong root type.
        let id1 = UUID().uuidString, id2 = UUID().uuidString, id3 = UUID().uuidString, id4 = UUID().uuidString
        put(s, id1 + ".proposal.json", okData.prefix(okData.count / 2))
        put(s, id2 + ".proposal.json", Data((0..<4000).map { UInt8(truncatingIfNeeded: $0 &* 131) }))
        put(s, id3 + ".proposal.json", Data())
        put(s, id4 + ".proposal.json", Data("[1,2,3]".utf8))
        // A good proposal under another proposal's name.
        put(s, UUID().uuidString + ".proposal.json", okData)
        // Oversized.
        var big = good()
        big.note = String(repeating: "x", count: 100)
        big.items = Array(repeating: big.items[0], count: 400)
        for i in big.items.indices { big.items[i].path = "/Users/x/" + String(repeating: "p", count: 1500) + "\(i)" }
        put(s, big.id + ".proposal.json", try enc.encode(big))
        // Each limit broken once.
        func variant(_ f: (inout Proposal) -> Void) throws {
            var p = good(); f(&p); put(s, p.id + ".proposal.json", try enc.encode(p))
        }
        try variant { $0.schemaVersion = 2 }
        try variant { $0.items = [] }
        try variant { $0.items[0].id = "../../x" }
        try variant { $0.items[0].id = "j-0123456789abcdef" }   // a Junk id in a Files proposal
        try variant { $0.items[0].path = "relative/path" }
        try variant { $0.items[0].path = "/Users/x/../../etc/passwd" }
        try variant { $0.items[0].allocated = -5 }
        try variant { $0.note = String(repeating: "n", count: ProposalLimits.noteLength + 1) }
        try variant { $0.client.name = String(repeating: "c", count: 200) }
        try variant { $0.expiresAt = $0.createdAt.addingTimeInterval(30 * 86_400) }
        // A symlink to a good proposal elsewhere is not followed.
        let elsewhere = s.folder + "/../elsewhere.json"
        FileManager.default.createFile(atPath: elsewhere, contents: okData)
        symlink(elsewhere, s.folder + "/" + ok.id + ".proposal.json")
        let (ps, skipped) = s.load()
        #expect(ps.isEmpty, "\(ps)")
        #expect(skipped.count == 17, "\(skipped.map(\.why))")
        #expect(s.waitingCount() == 0)
    }

    @Test func randomBytesNeverCrashTheParser() {
        var g = SystemRandomNumberGenerator()
        for n in [0, 1, 2, 7, 64, 512, 4096] {
            for _ in 0..<20 {
                let d = Data((0..<n).map { _ in UInt8.random(in: 0...255, using: &g) })
                if case .success = ProposalStore.parse(data: d, name: "x.proposal.json") { Issue.record("random bytes parsed") }
            }
        }
        // Valid JSON in odd shapes.
        for s in [#"{}"#, #"{"schemaVersion":1}"#, #"{"items":null}"#, #"null"#, #""x""#, String(repeating: "[", count: 5000)] {
            if case .success = ProposalStore.parse(data: Data(s.utf8), name: "x.proposal.json") { Issue.record("\(s.prefix(20)) parsed") }
        }
    }

    @Test func aStatusIdCannotNameAnotherFile() {
        let (t, s) = store(); defer { withExtendedLifetime(t) {} }
        #expect(s.status("../../Held/x") == nil)
        #expect(throws: ProposalStore.WriteError.badId) { try s.setStatus("../x", ProposalStatus(state: .done, at: Date())) }
        #expect(s.state("not-a-uuid") == nil)
    }

    @Test func pruneRemovesOnlyOldProposalFiles() throws {
        let (t, s0) = store()
        var s = s0
        let p = good()
        try s.write(p)
        t.write("home/" + AppSupport.relative + "/Proposals/keep-me.txt", bytes: 3)
        s.now = { Date().addingTimeInterval(9 * 86_400) }
        s.prune()
        #expect(s.load().proposals.isEmpty)
        #expect(FileManager.default.fileExists(atPath: s.folder + "/keep-me.txt"))
    }
}

/// The app's own read of chosen folders, as the Files tab makes it.
func read(_ roots: [String], _ home: String) -> FilesIndex {
    FilesScanner(options: FilesScanOptions.forChosen(roots, home: home, fullDiskAccess: false)).scan(roots)
}

@Suite struct ProposalChecks {
    @Test func aHandWrittenProposalOutsideTheChosenFoldersIsRefused() throws {
        let t = TempDir()
        let home = t.mkdirs("home")
        let inside = t.write("home/Movies/in.mov", bytes: 2 << 20)
        let outside = t.write("home/Documents/secret.pdf", bytes: 2 << 20)
        let keychain = t.write("home/Library/Keychains/login.db", bytes: 2 << 20)
        let deny = try DenyList.loadBundled()
        func item(_ p: String) -> Proposal.Item {
            let st = lstatItem(p)!
            return .init(id: AgentItemID.file(path: p, identity: ItemIdentity(st)), ruleId: "own-files", path: p, allocated: 1, frees: 1)
        }
        let p = Proposal(createdAt: Date(), kind: .files, client: .init(name: "hand", version: nil), note: nil,
                         items: [item(inside), item(outside), item(keychain), item("/etc/hosts"),
                                 .init(id: "f-0123456789abcdef", ruleId: "own-files", path: home + "/Movies/../Documents/secret.pdf", allocated: 1, frees: 1)])
        let (items, refused) = ProposalCheck.files(p, index: read([home + "/Movies"], home), chosen: [home + "/Movies"], denyList: deny, home: home)
        #expect(items.map(\.path) == [inside])
        #expect(refused.count == 4)
        // A chosen folder on the deny list does not help: the deny list refuses the item.
        let (items2, refused2) = ProposalCheck.files(p, index: read([home + "/Library/Keychains"], home), chosen: [home + "/Library/Keychains"], denyList: deny, home: home)
        #expect(items2.isEmpty)
        #expect(refused2.count == 5)
    }

    @Test func aFileThatChangedSinceTheReadIsRefused() throws {
        let t = TempDir()
        let home = t.mkdirs("home")
        let f = t.write("home/Movies/a.mov", bytes: 2 << 20)
        let id = AgentItemID.file(path: f, identity: ItemIdentity(lstatItem(f)!))
        unlink(f)
        t.write("home/Movies/a.mov", bytes: 3 << 20)
        let p = Proposal(createdAt: Date(), kind: .files, client: .init(name: "c", version: nil), note: nil,
                         items: [.init(id: id, ruleId: "own-files", path: f, allocated: 1, frees: 1)])
        let (items, refused) = ProposalCheck.files(p, index: read([home + "/Movies"], home), chosen: [home + "/Movies"], denyList: try DenyList.loadBundled(), home: home)
        #expect(items.isEmpty && refused.count == 1)
    }

    @Test func aDuplicateKeepsOnlyAConfirmedCopy() throws {
        let t = TempDir()
        let home = t.mkdirs("home")
        let a = t.write("home/Movies/a.mov", bytes: 2 << 20, byte: 0x41)
        let b = t.write("home/Movies/b.mov", bytes: 2 << 20, byte: 0x41)
        let c = t.write("home/Movies/c.mov", bytes: 2 << 20, byte: 0x42)
        let ia = ItemIdentity(lstatItem(a)!), ib = ItemIdentity(lstatItem(b)!), ic = ItemIdentity(lstatItem(c)!)
        func prop(keeps: String, _ ik: ItemIdentity) -> Proposal {
            Proposal(createdAt: Date(), kind: .files, client: .init(name: "c", version: nil), note: nil,
                     items: [.init(id: AgentItemID.duplicate(path: b, identity: ib), ruleId: "own-files", path: b, allocated: 1, frees: 1,
                                   keeps: KeptCopy(path: keeps, identity: ik))])
        }
        let deny = try DenyList.loadBundled()
        #expect(ProposalCheck.files(prop(keeps: a, ia), index: read([home + "/Movies"], home), chosen: [home + "/Movies"], denyList: deny, home: home).items.count == 1)
        // A forged copy that stays with other contents.
        #expect(ProposalCheck.files(prop(keeps: c, ic), index: read([home + "/Movies"], home), chosen: [home + "/Movies"], denyList: deny, home: home).items.isEmpty)
        // The copy that stays may not be the copy itself.
        #expect(ProposalCheck.files(prop(keeps: b, ib), index: read([home + "/Movies"], home), chosen: [home + "/Movies"], denyList: deny, home: home).items.isEmpty)
    }

    @Test func junkAcceptsOnlyIdsOfTheFreshReport() throws {
        let ident = ItemIdentity(device: 1, inode: 2, type: .directory, size: 0, mtimeNanos: 0)
        let item = JunkItem(ruleId: "user-caches", path: "/Users/x/Library/Caches/com.example.a", identity: ident, allocated: 10,
                            privateBytes: nil, ownerBundleId: nil, blockers: [], cautions: [], ticked: true)
        let g = JunkGroup(ruleId: "user-caches", group: "g", title: "t", what: "w", whyItRebuilds: "r", mustBeClosed: [], tickedByDefault: true,
                          items: [item], command: nil, allocated: 10, tickedAllocated: 10, refused: [])
        let report = JunkReport(rulesVersion: "1", denyListVersion: "1", home: "/Users/x", groups: [g], allocated: 10, tickedAllocated: 10,
                                processesNotInspected: nil)
        let good = AgentItemID.junk(ruleId: item.ruleId, path: item.path, identity: ident)
        let p = Proposal(createdAt: Date(), kind: .junk, client: .init(name: "c", version: nil), note: nil,
                         items: [.init(id: good, ruleId: "user-caches", path: item.path, allocated: 10, frees: 10),
                                 .init(id: "j-0123456789abcdef", ruleId: "user-caches", path: "/Users/x/Documents", allocated: 1, frees: 1)])
        let (keys, refused) = ProposalCheck.junk(p, report: report, denyList: try DenyList.loadBundled(), home: "/Users/x")
        #expect(keys == [item.ruleId + "\u{0}" + item.path])
        #expect(refused.map(\.path) == ["/Users/x/Documents"])
    }
}
