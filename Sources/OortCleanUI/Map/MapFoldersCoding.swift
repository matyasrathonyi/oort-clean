// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Map's folders as bytes, so the session can save them next to the Overview and the next launch can draw the
// Map before any scan. A cache like the index: versioned, checked, and ignored when anything is off. It is never a
// basis for a removal; Junk's plan comes from its own scan.

import Foundation

extension MapFolders {
    static let magic: [UInt8] = Array("OCMF".utf8)
    static let version: UInt8 = 1

    /// The folders as bytes. A child stores its name and its parent, not its whole path.
    public func encoded() -> Data {
        var w = ByteWriter()
        w.bytes(Self.magic); w.u8(Self.version)
        w.string(scanPrefix)
        w.i64(homeLooseFiles)
        w.u32(UInt32(folders.count))
        var parent = [Int32](repeating: -1, count: folders.count)
        for (i, f) in folders.enumerated() { for c in f.children { parent[Int(c)] = Int32(i) } }
        for (i, f) in folders.enumerated() {
            w.u8(f.kind.rawValue)
            w.i64(f.bytes)
            w.i32(parent[i])
            w.string(f.name)
            if parent[i] < 0 { w.string(f.path) }
        }
        w.u32(UInt32(groups.count))
        for g in groups {
            w.u8(g.kind.rawValue)
            w.u32(UInt32(g.members.count))
            for m in g.members { w.i32(m) }
        }
        return w.data
    }

    /// The folders from `encoded()`, or nil when the bytes are not a whole, current copy.
    public init?(decoding d: Data) {
        var r = ByteReader(d)
        guard r.bytes(4) == Self.magic, r.u8() == Self.version, let prefix = r.string(), let loose = r.i64(),
              let n = r.u32().map(Int.init), n <= 1_000_000 else { return nil }
        var out = MapFolders()
        out.scanPrefix = prefix
        out.homeLooseFiles = loose
        out.folders.reserveCapacity(n)
        for i in 0..<n {
            guard let k = r.u8().flatMap(MapKind.init(rawValue:)), let b = r.i64(), let p = r.i32(), let name = r.string(),
                  p < Int32(i) else { return nil }
            let path: String
            if p < 0 {
                guard let full = r.string() else { return nil }
                path = full
            } else {
                let pp = out.folders[Int(p)].path
                path = pp == "/" ? "/" + name : pp + "/" + name
                out.folders[Int(p)].children.append(Int32(i))
            }
            out.folders.append(Folder(path: path, name: name, bytes: b, children: [], kind: k))
        }
        guard let g = r.u32().map(Int.init), g <= MapKind.allCases.count else { return nil }
        for _ in 0..<g {
            guard let k = r.u8().flatMap(MapKind.init(rawValue:)), let m = r.u32().map(Int.init), m <= n else { return nil }
            var members: [Int32] = []
            members.reserveCapacity(m)
            for _ in 0..<m {
                guard let x = r.i32(), x >= 0, Int(x) < n else { return nil }
                members.append(x)
            }
            out.groups.append((k, members))
        }
        guard r.atEnd else { return nil }
        self = out
    }
}

struct ByteWriter {
    var data = Data()
    mutating func bytes(_ b: [UInt8]) { data.append(contentsOf: b) }
    mutating func u8(_ v: UInt8) { data.append(v) }
    mutating func int<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    mutating func u32(_ v: UInt32) { int(v) }
    mutating func i32(_ v: Int32) { int(v) }
    mutating func i64(_ v: Int64) { int(v) }
    mutating func string(_ s: String) {
        let u = Array(s.utf8)
        u32(UInt32(u.count)); bytes(u)
    }
}

struct ByteReader {
    let d: Data
    var at: Int
    init(_ d: Data) { self.d = d; at = d.startIndex }
    var atEnd: Bool { at == d.endIndex }
    mutating func bytes(_ n: Int) -> [UInt8]? {
        guard n >= 0, d.endIndex - at >= n else { return nil }
        defer { at += n }
        return Array(d[at..<at + n])
    }
    mutating func int<T: FixedWidthInteger>(_: T.Type) -> T? {
        let n = MemoryLayout<T>.size
        guard d.endIndex - at >= n else { return nil }
        var v: T = 0
        withUnsafeMutableBytes(of: &v) { d.copyBytes(to: $0, from: at..<at + n) }
        at += n
        return T(littleEndian: v)
    }
    mutating func u8() -> UInt8? { int(UInt8.self) }
    mutating func u32() -> UInt32? { int(UInt32.self) }
    mutating func i32() -> Int32? { int(Int32.self) }
    mutating func i64() -> Int64? { int(Int64.self) }
    mutating func string() -> String? {
        guard let n = u32(), n < 1 << 20, let b = bytes(Int(n)) else { return nil }
        return String(decoding: b, as: UTF8.self)
    }
}
