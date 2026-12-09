// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// Tools' own cleanups tell the truth (2026-12-09, after a real clean: the read after Done ticked two tools that had
// just run, the page offered "1.68 GB for its own tool to clean" with a filled Clean, the tools ran again and freed
// nothing, and the result said "Nothing on the list could be removed"). A tool that ran is not ticked by default again
// until it is due, also after a relaunch; no folder size is promised; the result of a run of tools alone names them and
// says what the disk measured. On dummy Macs only.

import Foundation
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import Testing

@MainActor @Suite(.serialized) struct ToolCleanupTests {
    func state(_ name: String) async throws -> AppModel {
        await (try #require(StageStates.all.first { $0.name == name })).model()
    }

    func parts(_ j: JunkModel) -> CleanParts { CleanParts(flow: j, step: j.step, progress: 1) }

    /// The tools that can run on this made-up Mac, ticked by their rule by default.
    func toolRules(_ j: JunkModel) -> [String] {
        (j.report?.groups ?? []).filter { $0.command?.ticked == true }.map(\.ruleId)
    }

    /// After a clean with its tools and Done, the read ticks none of the tools again: nothing that oort clean deletes
    /// is ticked, so the headline is "Nothing ticked" and Clean is not offered (its button is not filled).
    @Test func aSecondReadAfterACleanWithToolsOffersNoFilledClean() async throws {
        let m = try await state("junk after clean with tools")
        let j = m.junk
        #expect(j.step == .none && j.phase == .ready)
        #expect(!j.toolRuns.runs.isEmpty, "the tools ran")
        #expect(j.tickedCommands.isEmpty, "ticked again: \(j.tickedCommands.sorted())")
        #expect(j.total == 0 && !j.onlyToolsTicked)
        #expect(!j.canClean, "Clean is offered with nothing to clean")
        #expect(CanGo.figure(j).text == "Nothing ticked")
        #expect(CanGo.overviewFigure(m)?.text == "Nothing ticked")
        #expect(CanGo.sidebar(j) == nil)
        // The tools are still there to tick in Review, unticked.
        #expect(!toolRules(j).isEmpty)
        m.overview.stop()
    }

    /// A new app on the same Mac, as after a relaunch: the saved read shown at launch and a fresh read both keep the
    /// tools that ran unticked. After 7 days they are ticked again.
    @Test func aToolThatRanStaysUntickedAfterARelaunch() async throws {
        let disk = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        let first = JunkModel(services: disk.services())
        await first.scan()
        let tools = Set(toolRules(first).filter { first.tickedCommands.contains($0) })
        #expect(!tools.isEmpty)
        first.askToClean(); await first.confirmClean(); await first.done()
        #expect(first.tickedCommands.isEmpty)

        let again = JunkModel(services: disk.services())
        #expect(Set(again.toolRuns.runs.keys) == tools, "the record did not survive")
        again.showSaved()
        #expect(again.savedAt != nil && again.tickedCommands.isEmpty, "the saved read ticked \(again.tickedCommands.sorted())")
        await again.scan()
        #expect(again.tickedCommands.isEmpty, "a fresh read ticked \(again.tickedCommands.sorted())")

        var later = disk.services()
        later.now = { Date().addingTimeInterval(ToolRuns.window + 60) }
        let week = JunkModel(services: later)
        await week.scan()
        #expect(week.tickedCommands == tools, "after 7 days the tools are due again")
    }

    /// A tool whose folder grew since it ran is due again, and only that one.
    @Test func aToolWhoseFolderGrewIsDueAgain() async throws {
        let disk = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        let j = JunkModel(services: disk.services())
        await j.scan()
        let tools = toolRules(j).filter { j.tickedCommands.contains($0) }
        #expect(!tools.isEmpty)
        j.askToClean(); await j.confirmClean(); await j.done()
        #expect(j.tickedCommands.isEmpty)
        // A little growth is not enough.
        disk.grow(toolOf: tools[0], by: 50_000_000)
        await j.scan()
        #expect(j.tickedCommands.isEmpty, "50 MB made \(j.tickedCommands.sorted()) due")
        disk.grow(toolOf: tools[0], by: 2_000_000_000)
        await j.scan()
        #expect(j.tickedCommands == [tools[0]])
        // Due again, with nothing of the pile ticked: the pile's words, never the folder's size as what can go.
        j.ticked = []
        #expect(j.onlyToolsTicked && CanGo.figure(j).text == "1 tool cleanup")
        #expect(j.canClean && CanGo.cleanTitle(j) == "Clean")
    }

    /// A first read with only tools ticked: the headline counts what Clean runs ("1 tool cleanup", the owner,
    /// 2026-12-09) and promises no folder size, on the pile, in Review, on the Overview and before the clean; the exact
    /// list shows no size beside a tool.
    @Test func onlyToolsTickedCountsWhatCleanRuns() async throws {
        let m = try await state("junk tools due")
        let j = m.junk
        #expect(j.onlyToolsTicked && j.total == 0 && j.toolBytes > 0 && j.tickedToolTitles.count == 1)
        let one = CanGo.toolsOnly(1)
        #expect(one.text == "1 tool cleanup" && one.qualifier.isEmpty)
        #expect(CanGo.figure(j) == one)
        #expect(CanGo.reviewFigure(j) == one)
        #expect(CanGo.overviewFigure(m) == one)
        #expect(CanGo.cleanTitle(j) == "Clean" && CanGo.sidebar(j) == nil)
        let line = JunkView.toolsLine(j.tickedToolTitles, pile: true)
        #expect(line.hasPrefix(Format.list(j.tickedToolTitles)) && line.hasSuffix("what goes."), "\(line)")
        j.askToClean()
        let p = parts(j)
        #expect(p.figure == one)
        #expect(!p.commandRows.isEmpty && p.commandRows.allSatisfy { $0.bytes < 0 })
        m.overview.stop()

        let n = try await state("junk tools due two")
        #expect(n.junk.onlyToolsTicked && n.junk.tickedToolTitles.count == 2)
        let two = CanGo.figure(n.junk)
        #expect(two.text == "2 tool cleanups" && CanGo.reviewFigure(n.junk) == two && CanGo.overviewFigure(n) == two)
        #expect(JunkView.toolsLine(n.junk.tickedToolTitles, pile: true).hasPrefix(Format.list(n.junk.tickedToolTitles)))
        n.junk.askToClean()
        #expect(parts(n.junk).figure == two)
        // A count in words never rolls from a size: it swaps.
        #expect(SwapKey.figure("2 tool cleanups") != SwapKey.figure("1.74 GB"))
        #expect(SwapKey.figure("1 tool cleanup") != SwapKey.figure("2 tool cleanups"))
        n.overview.stop()
    }

    /// The result of a run of tools alone: their names and what the disk measured. With nothing gained, no figure and
    /// never "Zero KB" or "could not be removed"; with space gained, that figure as freed.
    @Test func theResultOfAToolsOnlyRunSaysWhatHappened() async throws {
        let m = try await state("junk tools again freed")
        let j = m.junk
        guard case .freed(let o) = j.step else { Issue.record("not freed: \(j.step)"); return }
        #expect(o.freedItems == 0 && o.removed.isEmpty && !o.commands.isEmpty && (o.gained ?? 0) <= 0)
        let p = parts(j)
        #expect(p.toolsOnly)
        #expect(p.title == "Nothing was freed")
        #expect(p.figure == nil)
        let s = try #require(p.sentence)
        for name in p.toolsRan { #expect(s.contains(name), "\(s)") }
        #expect(s.hasSuffix("the free space did not grow."), "\(s)")
        #expect(!s.contains("could not be removed") && !s.contains("Zero"))
        #expect(!p.problem && p.note == nil)

        let n = try await state("junk tools freed")
        guard case .freed(let f) = n.junk.step else { Issue.record("not freed: \(n.junk.step)"); return }
        #expect((f.gained ?? 0) > 0)
        let q = parts(n.junk)
        #expect(q.title == "Space freed")
        #expect(q.figure?.qualifier == "freed" && q.figure?.text == Format.bytes(f.gained ?? 0))
        #expect(q.sentence == "\(Format.list(q.toolsRan)) ran \(q.toolsRan.count == 1 ? "its own cleanup" : "their own cleanups"). Measured on the disk before and after.")
        m.overview.stop(); n.overview.stop()
    }
}
