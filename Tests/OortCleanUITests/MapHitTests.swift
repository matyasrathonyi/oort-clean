// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// What a press on the Map acts on (`MapHit`): the deepest block drawn with its own label, slivers belong to their
// labelled ancestor, a finger a few points off a labelled block still gets it, and hover shows the same block.

import AppKit
import CoreGraphics
@testable import OortCleanUI
import Testing

@MainActor @Suite struct MapHitTests {
    static let gb: Int64 = 1_000_000_000

    /// A disk like the owner's screenshot: Your files, ~/Pictures inside it, the Photos Library inside that.
    static func tree() -> MapNode {
        func id(_ s: String) -> MapID { mapID(s) }
        let pictures = MapNode(id: id("pictures"), name: "~/Pictures", bytes: 489 * gb / 10, kind: .yourFiles, children: [
            MapNode(id: id("photos"), name: "Photos Library.photoslibrary", bytes: 448 * gb / 10, kind: .yourFiles),
            MapNode(id: id("pic-rest"), name: "Other pictures", bytes: 4 * gb, kind: .yourFiles),
            MapNode(id: id("sliver"), name: "A small file", bytes: gb / 10, kind: .yourFiles),
        ])
        let files = MapNode(id: id("files"), name: "Your files", bytes: 112 * gb, kind: .yourFiles, children: [
            pictures,
            MapNode(id: id("movies"), name: "~/Movies", bytes: 197 * gb / 10, kind: .yourFiles),
            MapNode(id: id("downloads"), name: "~/Downloads", bytes: 194 * gb / 10, kind: .yourFiles),
            MapNode(id: id("documents"), name: "~/Documents", bytes: 152 * gb / 10, kind: .yourFiles),
            MapNode(id: id("music"), name: "~/Music", bytes: 9 * gb, kind: .yourFiles),
        ])
        let apps = MapNode(id: id("apps"), name: "Apps", bytes: 50 * gb, kind: .apps, children: [
            MapNode(id: id("applications"), name: "/Applications", bytes: 37 * gb, kind: .apps),
            MapNode(id: id("libapps"), name: "~/Library", bytes: 13 * gb, kind: .apps),
        ])
        let system = MapNode(id: id("system"), name: "macOS and system", bytes: 37 * gb, kind: .system)
        return MapNode(id: MapAdapter.rootID, name: "Macintosh HD", bytes: 199 * gb, kind: .system, children: [files, apps, system])
    }

    struct Fixture {
        var blocks: [LiveBlock]
        var labelled: Set<MapID>
        func rect(_ s: String) -> CGRect { blocks.first { $0.block.id == mapID(s) }!.rect }
        func target(_ p: CGPoint) -> MapID? { MapHit.target(blocks, at: p, labelled: { labelled.contains($0) })?.block.id }
    }

    static func fixture(size: CGSize = CGSize(width: 864, height: 520)) -> Fixture {
        let l = MapLayoutEngine.layout(root: tree(), focus: MapAdapter.rootID, bounds: CGRect(origin: .zero, size: size))
        let a = MapAnimator()
        a.apply(l, snap: true)
        a.finish()
        return Fixture(blocks: a.blocks, labelled: Set(MapLabels.images(for: l, dark: false, scale: 2).keys))
    }

    @Test func aPressActsOnTheDeepestLabelledBlock() throws {
        let f = Self.fixture()
        // The layout nests three levels here, and the Photos Library carries its own label.
        #expect(f.labelled.contains(mapID("photos")))
        let photos = f.rect("photos")
        #expect(f.target(CGPoint(x: photos.midX, y: photos.midY)) == mapID("photos"))
        // ~/Pictures' own label strip is ~/Pictures, not Your files.
        let pictures = f.rect("pictures")
        #expect(f.target(CGPoint(x: pictures.minX + 20, y: pictures.minY + 12)) == mapID("pictures"))
        // Your files' label strip is Your files.
        let files = f.rect("files")
        #expect(f.target(CGPoint(x: files.minX + 20, y: files.minY + 12)) == mapID("files"))
    }

    @Test func anUnlabelledSliverBelongsToItsNearestLabelledAncestor() throws {
        let f = Self.fixture()
        let sliver = try #require(f.blocks.first { $0.block.id == mapID("sliver") })
        #expect(!f.labelled.contains(mapID("sliver")))
        let r = sliver.rect
        // Deep inside the sliver, farther than the slop from any labelled sibling: its labelled parent.
        let p = CGPoint(x: r.midX, y: r.midY)
        let siblings = ["photos", "pic-rest"].filter { f.labelled.contains(mapID($0)) }.map { f.rect($0) }
        if siblings.allSatisfy({ MapHit.distance(p, $0) > MapHit.slop }) {
            #expect(f.target(p) == mapID("pictures"))
        } else {
            // Within the slop of a labelled sibling: that sibling, never the sliver itself.
            #expect(f.target(p) != mapID("sliver"))
        }
    }

    @Test func aFingerAFewPointsOffALabelledBlockStillGetsIt() {
        let f = Self.fixture()
        let photos = f.rect("photos")
        // In ~/Pictures' padding, just left of and just below the Photos Library: still the Photos Library.
        #expect(f.target(CGPoint(x: photos.minX - 2, y: photos.midY)) == mapID("photos"))
        #expect(f.target(CGPoint(x: photos.midX, y: photos.maxY + MapHit.slop - 1)) == mapID("photos"))
        // In the gap between two top blocks, in no block at all: the nearer top block.
        let files = f.rect("files")
        #expect(f.target(CGPoint(x: files.maxX + 1, y: files.midY)) == mapID("files"))
        // Far outside the slop, on the parent's own strip: the parent.
        let pictures = f.rect("pictures")
        #expect(f.target(CGPoint(x: pictures.minX + 20, y: pictures.minY + 10)) == mapID("pictures"))
    }

    @Test func aPressOnABlockWithSomethingInsideMakesItTheRoot() {
        let f = Self.fixture()
        let pictures = f.blocks.first { $0.block.id == mapID("pictures") }!.block
        #expect(MapHit.action(for: pictures, focus: MapAdapter.rootID, pick: { _ in false }) == .zoom(mapID("pictures")))
        // The Photos Library holds nothing here: the Map goes into the folder that holds it, so it is drawn as large
        // as it can be. The Files Map picks a file instead.
        let photos = f.blocks.first { $0.block.id == mapID("photos") }!.block
        #expect(MapHit.action(for: photos, focus: MapAdapter.rootID, pick: { _ in false }) == .zoom(mapID("pictures")))
        #expect(MapHit.action(for: photos, focus: MapAdapter.rootID, pick: { _ in true }) == .picked)
        // Already inside its folder: nothing more than the press.
        #expect(MapHit.action(for: photos, focus: mapID("pictures"), pick: { _ in false }) == .nothing)
    }

    @Test func theMapZoomsIntoThePressedBlockAndHoverShowsTheSameBlock() async throws {
        let v = MapNSView(frame: CGRect(x: 0, y: 0, width: 864, height: 520))
        v.update(tree: Self.tree(), version: 1, arrival: .instant, focus: MapAdapter.rootID, dark: false, reduceMotion: false)
        var zoomed: [MapID] = []
        var hovered: MapID?
        v.onZoom = { zoomed.append($0) }
        v.onHover = { hovered = $0?.id }
        let pictures = try #require(v.animator.blocks.first { $0.block.id == mapID("pictures") })
        let p = CGPoint(x: pictures.rect.minX + 20, y: pictures.rect.minY + 12)
        v.pointerMoved(to: p)
        #expect(hovered == mapID("pictures"))
        v.pointerDown(at: p, source: .pointer)
        v.pointerUp(at: p)
        // The press is drawn on ~/Pictures, not on Your files.
        #expect(v.pressedBlock == mapID("pictures"))
        await v.pendingPress?.value
        #expect(zoomed == [mapID("pictures")])
    }

    /// A right click (and a Control-click) opens the menu of the block a press there would act on, in `MapMenu`'s
    /// order; the block keeps its outline while the menu is open, and a block that is no place still gets the menu.
    @Test func aRightClickOpensTheMenuOfThePressedBlockAndKeepsItsOutline() throws {
        let v = MapNSView(frame: CGRect(x: 0, y: 0, width: 864, height: 520))
        let win = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        win.contentView = v
        v.update(tree: Self.tree(), version: 1, arrival: .instant, focus: MapAdapter.rootID, dark: false, reduceMotion: false)
        var asked: [MapID] = []
        var removed: [MapID] = []
        var hovered: MapID?
        v.onHover = { hovered = $0?.id }
        v.menuFor = { id in
            asked.append(id)
            return id == mapID("pictures") ? MapMenu(path: "/Users/x/Pictures", canRemove: true, remove: { removed.append(id) }) : .none
        }
        let pictures = try #require(v.animator.blocks.first { $0.block.id == mapID("pictures") })
        let p = CGPoint(x: pictures.rect.minX + 20, y: pictures.rect.minY + 12)
        // The view is flipped; an event's location is in the window's coordinates, bottom up.
        let event = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: CGPoint(x: p.x, y: v.bounds.height - p.y),
                                                    modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber, context: nil,
                                                    eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = try #require(v.menu(for: event))
        #expect(asked == [mapID("pictures")])
        #expect(menu.items.filter { !$0.isSeparatorItem }.map(\.title) == MapMenu.titles)
        #expect(menu.items.filter { !$0.isSeparatorItem }.map(\.isEnabled) == [true, true, true, true, false])
        #expect(hovered == mapID("pictures") && v.openMenu?.block == mapID("pictures"))
        // The pointer moving while the menu is open does not move the outline.
        v.pointerMoved(to: CGPoint(x: 2, y: 2))
        #expect(hovered == mapID("pictures"))
        // Remove hands the choice to the page's menu, for this block.
        let remove = try #require(menu.items.first { $0.title == MapMenu.remove })
        _ = remove.target?.perform(remove.action, with: remove)
        #expect(removed == [mapID("pictures")])
        v.menuDidClose(menu)
        #expect(v.openMenu == nil)
        // VoiceOver and Full Keyboard Access see "show menu" on every block element.
        let elements = (v.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        #expect(!elements.isEmpty && elements.allSatisfy { $0.accessibilityActionNames().contains(.showMenu) })
        // A group is no single place: the menu still opens, every item disabled.
        let group = try #require(v.animator.blocks.first { $0.block.level == 1 && $0.block.id != mapID("pictures") })
        let m2 = try #require(v.contextMenu(for: group))
        #expect(m2.items.filter { !$0.isSeparatorItem }.allSatisfy { !$0.isEnabled })
    }
}

/// The pointer's path (docs/DESIGN.md section 9, "Hover"): the index the Map keeps at rest answers as a scan of every
/// block does, and the page hears of a new block only when the block changes.
@MainActor @Suite struct HoverPath {
    /// The rule of `MapHit.target` as it was written before the index: every block looked at for every question.
    static func scanAll(_ blocks: [LiveBlock], at p: CGPoint, labelled: (MapID) -> Bool, slop: CGFloat = MapHit.slop) -> LiveBlock? {
        let live = blocks.filter { !$0.leaving && $0.block.level >= 1 && $0.opacity > 0.5 }
        guard !live.isEmpty else { return nil }
        var byID: [MapID: LiveBlock] = [:]
        for b in live { byID[b.block.id] = b }
        func ancestors(_ b: LiveBlock) -> [LiveBlock] {
            var out: [LiveBlock] = []
            var cur = b
            while let p = byID[cur.block.parent], p.block.id != cur.block.id, p.block.level >= 1 { out.append(p); cur = p }
            return out
        }
        func isInside(_ b: LiveBlock, _ a: LiveBlock) -> Bool { ancestors(b).contains { $0.block.id == a.block.id } }
        let strict = live.last { $0.rect.contains(p) }
        var base: LiveBlock?
        if let s = strict { base = ([s] + ancestors(s)).first { labelled($0.block.id) } ?? ([s] + ancestors(s)).last }
        var best: (LiveBlock, CGFloat)?
        for b in live where labelled(b.block.id) && b.block.id != base?.block.id {
            if let base, !isInside(b, base) { continue }
            let d = MapHit.distance(p, b.rect)
            guard d <= slop else { continue }
            if best == nil || d < best!.1 - 0.001 || (abs(d - best!.1) <= 0.001 && b.block.level > best!.0.block.level) { best = (b, d) }
        }
        return best?.0 ?? base
    }

    @Test(arguments: [MapMetrics.standard, MapMetrics.dense])
    func theIndexAnswersAsAScanOfEveryBlock(_ m: MapMetrics) {
        let bounds = CGRect(x: 0, y: 0, width: 880, height: 420)
        let tree = MapSamples.synthetic(blocks: 2_000)
        let l = MapLayoutEngine.layout(root: tree, focus: tree.id, bounds: bounds, metrics: m)
        let labels = MapLabels.images(for: l, dark: false, scale: 2)
        let a = MapAnimator()
        a.apply(l, snap: true)
        a.finish()
        let labelled: (MapID) -> Bool = { labels[$0] != nil }
        let index = MapHitIndex(a.blocks, labelled: labelled)
        var rng = SystemRandomNumberGenerator()
        var points: [CGPoint] = []
        // A grid over the Map and a little outside it, every edge and gap, and random points.
        for x in stride(from: -8.0, through: 888, by: 3.5) { for y in stride(from: -8.0, through: 428, by: 7) { points.append(CGPoint(x: x, y: y)) } }
        for _ in 0..<2_000 { points.append(CGPoint(x: .random(in: -10...890, using: &rng), y: .random(in: -10...430, using: &rng))) }
        for b in a.blocks { points += [CGPoint(x: b.rect.minX - 2, y: b.rect.midY), CGPoint(x: b.rect.maxX + 3, y: b.rect.minY - 1)] }
        var differ = 0
        for p in points where index.target(at: p)?.block.id != Self.scanAll(a.blocks, at: p, labelled: labelled)?.block.id { differ += 1 }
        #expect(differ == 0, "\(differ) of \(points.count) points answered differently")
    }

    @Test func thePageHearsOnlyWhenTheBlockChanges() {
        let v = MapNSView(frame: CGRect(x: 0, y: 0, width: 880, height: 420))
        v.metrics = .dense
        let tree = MapSamples.synthetic(blocks: 2_000)
        v.update(tree: tree, version: 1, arrival: .instant, focus: tree.id, dark: false, reduceMotion: false)
        var heard: [MapID?] = []
        v.onHover = { heard.append($0?.id) }
        var expected: [MapID?] = []
        var previous: MapID?
        for i in 0..<600 {
            let p = CGPoint(x: 2 + Double(i) * 1.45, y: 3 + Double(i) * 0.69)
            let id = v.target(at: p)?.block.id
            if id != previous { expected.append(id); previous = id }
            v.pointerMoved(to: p)
        }
        // Six hundred moves; the page heard once per block crossed, nothing more.
        #expect(heard == expected)
        #expect(heard.count >= 3 && heard.count < 60, "heard \(heard.count), blocks \(v.animator.blocks.count)")
        #expect(v.hovered == v.target(at: CGPoint(x: 2 + 599 * 1.45, y: 3 + 599 * 0.69))?.block.id)
        // What lights up is exactly what a press would act on, and the line says the same block's words.
        let p = CGPoint(x: 300, y: 200)
        v.pointerMoved(to: p)
        let t = v.target(at: p)
        #expect(v.hovered == t?.block.id)
        var said: MapHover?
        v.onHover = { said = $0 }
        v.pointerMoved(to: CGPoint(x: -50, y: -50))
        v.pointerMoved(to: p)
        #expect(said?.detail == t?.block.detail)
        #expect(said?.detail.name == t?.block.name)
    }
}
