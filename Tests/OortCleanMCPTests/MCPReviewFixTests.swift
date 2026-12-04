// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The safety review of 2026-12-05, findings 2 and 3, at the server: an agent cannot propose both copies of a file
// through large_files ids, in one proposal or two, and cannot mix copies of duplicates with other files. Temporary
// home only.

import Foundation
import OortCleanCore
@testable import OortCleanMCP
import Testing

@Suite struct MCPReviewFixes {
    func twoCopies() -> (MCPHome, MCPServer) {
        let h = MCPHome()
        h.write("Movies/x.mov", bytes: 2 * MCPHome.mb, seed: 1)
        h.write("Movies/y.mov", bytes: 2 * MCPHome.mb, seed: 1)
        h.write("Movies/c.mov", bytes: 3 * MCPHome.mb, seed: 2)
        h.write("Movies/d.mov", bytes: 3 * MCPHome.mb, seed: 2)
        h.write("Movies/single.mov", bytes: 4 * MCPHome.mb, seed: 3)
        h.choose(["Movies"])
        return (h, h.server())
    }

    func fileIds(_ s: MCPServer, _ names: [String]) -> [String] {
        let files = (result(call(s, "large_files"))["files"] as? [[String: Any]]) ?? []
        return names.compactMap { n in files.first { ($0["path"] as? String)?.hasSuffix("/" + n) == true }?["id"] as? String }
    }

    /// Review R-M1: both copies of one file through large_files ids, in one proposal.
    @Test func bothCopiesThroughLargeFilesAreRefused() {
        let (h, s) = twoCopies()
        let ids = fileIds(s, ["x.mov", "y.mov"])
        #expect(ids.count == 2)
        let r = call(s, "propose_clean", ["ids": ids, "note": "Duplicates; one copy of each stays."])
        #expect(r["isError"] as? Bool == true)
        #expect(ProposalStore(share: h.share).load().proposals.isEmpty)
    }

    /// The same split across two proposals: the first is refused already, so the second can never complete a pair.
    @Test func oneCopyThroughLargeFilesIsRefused() {
        let (h, s) = twoCopies()
        for name in ["x.mov", "y.mov"] {
            let r = call(s, "propose_clean", ["ids": fileIds(s, [name])])
            #expect(r["isError"] as? Bool == true)
        }
        #expect(ProposalStore(share: h.share).load().proposals.isEmpty)
        // A file with no copy is still proposed.
        #expect(call(s, "propose_clean", ["ids": fileIds(s, ["single.mov"])])["isError"] as? Bool == false)
    }

    /// Review R-M2: a duplicates id and large_files ids in one proposal.
    @Test func duplicatesAndPlainIdsDoNotMix() throws {
        let (h, s) = twoCopies()
        let groups = (result(call(s, "duplicates"))["groups"] as? [[String: Any]]) ?? []
        let small = try #require(groups.first { ($0["size"] as? Int) == 2 * MCPHome.mb })
        let dId = try #require(((small["copies"] as? [[String: Any]]) ?? []).first { ($0["stays"] as? Bool) == false }?["id"] as? String)
        let r = call(s, "propose_clean", ["ids": [dId] + fileIds(s, ["single.mov"])])
        #expect(r["isError"] as? Bool == true)
        #expect(sentence(r).contains("not both"))
        #expect(ProposalStore(share: h.share).load().proposals.isEmpty)
    }

    /// A hand-written proposal file that mixes them is not read by the app at all.
    @Test func aMixedProposalFileIsSkipped() throws {
        let (h, _) = twoCopies()
        let ident = ItemIdentity(device: 1, inode: 2, type: .file, size: 3, mtimeNanos: 4)
        let p = Proposal(createdAt: Date(), kind: .files, client: .init(name: "hand", version: nil), note: nil, items: [
            .init(id: AgentItemID.duplicate(path: h.home + "/Movies/x.mov", identity: ident), ruleId: "own-files", path: h.home + "/Movies/x.mov",
                  allocated: 1, frees: 1, keeps: KeptCopy(path: h.home + "/Movies/y.mov", identity: ident)),
            .init(id: AgentItemID.file(path: h.home + "/Movies/c.mov", identity: ident), ruleId: "own-files", path: h.home + "/Movies/c.mov",
                  allocated: 1, frees: 1),
        ])
        try ProposalStore(share: h.share).write(p)
        let (ps, skipped) = ProposalStore(share: h.share).load()
        #expect(ps.isEmpty)
        #expect(skipped.first?.why == "it mixes copies of duplicates and other files")
    }
}
