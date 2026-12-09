// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// A step of a page (docs/DESIGN.md section 4, "A step of a page"): Junk's pile becoming a clean's result and back.
// What can be measured without a screen: the swap never shows the old and the new words on top of each other and is
// over in 300 ms; a figure rolls only from a number to a number, its words swap on their own; the blocks of the pile
// leave from where they are, never jump between two frames, and what is set aside is gone in half a glide; the header
// takes the new words' room at once and never holds the old and the new together. The films of the change are drawn by
// `oortclean-shots <folder> --live-films-only`.

import AppKit
import CoreGraphics
import Foundation
@testable import OortCleanUI
import SwiftUI
import Testing

@Suite struct StepSwapTests {
    static let frame = 1.0 / 60

    @Test func theOldAndTheNewAreNeverReadTogetherAndTheSwapIsShort() {
        #expect(SwapTiming.length <= 0.300 + 1e-9)
        var t = 0.0
        var last = SwapTiming.opacities(at: 0)
        #expect(last.old == 1 && last.new == 0)
        while t <= SwapTiming.length + 0.05 {
            let o = SwapTiming.opacities(at: t)
            // Never both there: the new shows only once the old is gone.
            #expect(o.new == 0 || o.old == 0, "at \(t) s the old is at \(o.old) and the new at \(o.new)")
            // The old only goes, the new only comes.
            #expect(o.old <= last.old + 1e-9 && o.new >= last.new - 1e-9)
            last = o
            t += 0.001
        }
        let end = SwapTiming.opacities(at: SwapTiming.length)
        #expect(end.old == 0 && end.new > 0.999)
    }

    @Test func aFigureRollsOnlyFromANumberToANumber() {
        let k = SwapKey.figure
        #expect(k("5.8 GB") == k("6.1 GB"))
        #expect(k("12.45 GB") == k("12.45 GB"))
        // A figure that goes to words or to a blank line swaps.
        #expect(k("5.8 GB") != k(" "))
        #expect(k("Looking…") != k("1.2 GB"))
        #expect(k("Zero KB") != k("Looking…"))
        // A count in words is words: "2 tool cleanups" swaps with a size, and with "1 tool cleanup".
        #expect(k("2 tool cleanups") != k("1.74 GB"))
        #expect(k("1 tool cleanup") != k("2 tool cleanups"))
        #expect(k("512 bytes") == k("1.2 GB"))
        // The words beside it swap on their own; "so far" comes and goes without a swap.
        let q = SwapKey.qualifier
        #expect(q("can go so far") == q("can go"))
        #expect(q("can go") != q("chosen of 18.45 GB found"))
        #expect(q("can go") != q("freed"))
        // The filled button: its figure rolls, a new name swaps.
        #expect(SwapKey.title("Clean 12.45 GB") == SwapKey.title("Clean 13 GB"))
        #expect(SwapKey.title("Clean 12.45 GB") != SwapKey.title("Done"))
        #expect(SwapKey.title("Clean") != SwapKey.title("Done"))
    }

    /// The pile at rest, then a clean that frees at once takes the stage: every block leaves from exactly where it
    /// rests, no block moves further between two frames than the spring carries it, what is ticked heads for the disk
    /// and what is set aside fades in place, gone by half a glide.
    @Test func thePileLeavesFromWhereItIsWithoutAJump() {
        func block(_ id: String, _ r: CGRect, ticked: Bool) -> SceneBlock<String> {
            var b = SceneBlock(id: id, rect: r, content: id)
            if ticked { b.leaveTo = CGPoint(x: 600, y: 300) } else { b.fadeOnly = true }
            return b
        }
        let rest = [block("a", CGRect(x: 0, y: 0, width: 300, height: 200), ticked: true),
                    block("b", CGRect(x: 308, y: 0, width: 200, height: 200), ticked: false),
                    block("c", CGRect(x: 0, y: 208, width: 508, height: 120), ticked: false)]
        // The pile arrived long ago: every block is at rest, to within a hundredth of a point.
        let atRest = ScenePlan.tracks(from: [], at: 0, to: rest, reduceMotion: false, stagger: false)
        let leaving = ScenePlan.tracks(from: atRest, at: 5, to: [], reduceMotion: false)
        func near(_ a: CGRect, _ b: CGRect) -> Bool {
            max(abs(a.minX - b.minX), abs(a.minY - b.minY), abs(a.width - b.width), abs(a.height - b.height)) < 0.01
        }
        #expect(leaving.count == 3)
        // The spring's fastest step: critically damped from rest, its speed peaks at omega * distance / e.
        let farthest = 700.0
        let most = SceneMotion.omega * farthest / M_E * Self.frame + 0.5
        for tr in leaving {
            let start = tr.frame(at: 0, reduceMotion: false)
            #expect(near(start.rect, rest.first { $0.id == tr.id }!.rect), "\(tr.id) jumps when the clean starts")
            #expect(abs(start.opacity - 1) < 1e-9)
            var last = start
            var t = Self.frame
            while t < 0.6 {
                let f = tr.frame(at: t, reduceMotion: false)
                let step = max(abs(f.rect.minX - last.rect.minX), abs(f.rect.minY - last.rect.minY),
                               abs(f.rect.width - last.rect.width), abs(f.rect.height - last.rect.height))
                #expect(Double(step) <= most, "\(tr.id) moves \(step) pt in one frame at \(t) s")
                #expect(f.opacity <= last.opacity + 1e-9)
                last = f
                t += Self.frame
            }
            if tr.fadeOnly {
                #expect(tr.frame(at: SceneMotion.setAside, reduceMotion: false).opacity < 1e-9)
                #expect(tr.frame(at: SceneMotion.setAside / 2, reduceMotion: false).rect == start.rect)
            }
        }
        // With Reduce Motion nothing moves: every block fades where it is.
        for tr in ScenePlan.tracks(from: atRest, at: 5, to: [], reduceMotion: true) {
            #expect(near(tr.frame(at: 0.1, reduceMotion: true).rect, rest.first { $0.id == tr.id }!.rect))
        }
    }

    /// The header takes the room of the new words the moment they change, so a sentence of two lines becoming one
    /// closes up on the glide: it never holds the old and the new together, which would push the picture down and then
    /// make it jump up when the old words go.
    @MainActor @Test func theHeaderNeverHoldsTheOldAndTheNewWordsTogether() async {
        let probe = StageProbe()
        let long = "Nothing on the pile goes. Unavailable simulators, Go build cache and uv cache run their own cleanups, "
            + "and this sentence is long enough to take two lines at this width."
        let words = Words(title: "Junk", sentence: long)
        let size = CGSize(width: 520, height: 400)
        let host = NSHostingView(rootView: HeaderHost(words: words).environment(\.stageProbe, probe))
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: size)
        let w = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        w.contentView = host
        func settle() async {
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(30))
            host.layoutSubtreeIfNeeded()
        }
        await settle()
        let twoLines = probe.frames[.header]?.height ?? 0
        words.title = "Freeing the space"
        words.sentence = "Each item is checked again, then deleted for good."
        await settle()
        let oneLine = probe.frames[.header]?.height ?? 0
        #expect(twoLines > 0 && oneLine > 0)
        #expect(oneLine < twoLines, "the header kept the old sentence's room: \(oneLine) pt, was \(twoLines) pt")
        // Long after the swap the room is still the new words', not more.
        try? await Task.sleep(for: .milliseconds(400))
        await settle()
        let settled = probe.frames[.header]?.height ?? 0
        #expect(settled <= oneLine + 0.5 && settled < twoLines, "the header grew back to \(settled) pt")
    }
}

@MainActor @Observable private final class Words {
    var title: String
    var sentence: String
    init(title: String, sentence: String) { self.title = title; self.sentence = sentence }
}

private struct HeaderHost: View {
    var words: Words
    var body: some View {
        Stage(title: words.title, figure: StageFigure(text: "5.8 GB", value: 5.8, qualifier: "for its own tool to clean"),
              sentence: words.sentence) {
            Color.clear
        } quiet: {
            EmptyView()
        } filled: {
            Text("Clean")
        }
    }
}
