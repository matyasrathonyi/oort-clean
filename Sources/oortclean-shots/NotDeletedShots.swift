// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// An item whose delete began and could not finish (SPEC section 3 rule 8), drawn off screen
// (`oortclean-shots <folder> --not-deleted-only`): real cleans in a temporary home folder, one cache folder holding a
// locked file. The result of a clean that frees at once, Recently removed with that item alone, Settings' Cleaning,
// and, with the Settings switch on and one item on the keep list, the result of "Free now" and Recently removed with
// a held item beside it. Light and dark. Only the temporary folder is touched; its lock is lifted and it is removed.

import AppKit
import Darwin
import OortCleanCore
import OortCleanUI
import SwiftUI

@MainActor enum NotDeletedShots {
    static func run(make: (String) throws -> Services, render: (AnyView, String, Bool) -> Void) async {
        for dark in [false, true] {
            let sfx = dark ? "dark" : "light"
            for keep in [false, true] {
                let base = (NSTemporaryDirectory() as NSString).appendingPathComponent("oortclean-notdeleted-shots-" + UUID().uuidString)
                try? FileManager.default.createDirectory(atPath: base + "/home", withIntermediateDirectories: true)
                var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
                let root = realpath(base, &buf) != nil ? String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) : base
                let home = root + "/home"
                func write(_ rel: String, mb: Int) -> String {
                    let p = home + "/" + rel
                    try? FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                    FileManager.default.createFile(atPath: p, contents: Data(repeating: 0x5A, count: mb << 20))
                    return p
                }
                _ = write("Library/Caches/com.example.browser/cache.db", mb: 24)
                let locked = write("Library/Caches/com.example.browser/locked.db", mb: 1)
                let music = write("Library/Caches/com.example.music/artwork.bin", mb: 12)
                _ = write("Library/Caches/com.example.editor/index.bin", mb: 6)
                chflags(locked, UInt32(UF_IMMUTABLE))
                defer {
                    if let en = FileManager.default.enumerator(atPath: root) {
                        while let rel = en.nextObject() as? String { chflags(root + "/" + rel, 0) }
                    }
                    try? FileManager.default.removeItem(atPath: root)
                }
                guard let s = try? make(home) else { print("no services"); return }
                let m = AppModel(overview: OverviewModel(services: s), junk: JunkModel(services: s), tab: .junk)
                m.keepsRemoved = keep
                await m.junk.scan()
                m.junk.tickedCommands = []
                await m.junk.clean(from: .junk)
                if keep {
                    await m.junk.done()
                    m.settings.lists.addKeep((music as NSString).deletingLastPathComponent)
                    if let h = m.junk.held.first { await m.junk.freeNow(h.folder) }
                    render(AnyView(RootView(model: m).drawnOffscreen()), "free-notdeleted-\(sfx)", dark)
                    await m.junk.done()
                    m.junk.detail = true
                    render(AnyView(RootView(model: m).drawnOffscreen()), "recently-removed-mixed-\(sfx)", dark)
                } else {
                    render(AnyView(RootView(model: m).drawnOffscreen()), "clean-notdeleted-\(sfx)", dark)
                    await m.junk.done()
                    m.junk.detail = true
                    render(AnyView(RootView(model: m).drawnOffscreen()), "recently-removed-notdeleted-\(sfx)", dark)
                    m.openSettings()
                    await m.settings.readHeld()
                    render(AnyView(RootView(model: m).drawnOffscreen()), "settings-notdeleted-\(sfx)", dark)
                }
            }
        }
    }
}
