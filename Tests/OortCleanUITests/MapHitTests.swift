// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// What a press on the Map acts on (`MapHit`): the deepest block drawn with its own label, slivers belong to their
// labelled ancestor, a finger a few points off a labelled block still gets it, and hover shows the same block.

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
}
