// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// What `oortclean mcp` reads of the app's own folder (SPEC section 5): the saved reads, the folders the Overview's
// lists of the person's own files read, and the holding folder. An agent only reads; nothing in this file removes or changes anything a person
// owns.

import Darwin
import Foundation

/// Where the app and the agents' read-only server meet: folders under the app's own folder in Application Support.
public struct AgentShare: Sendable, Equatable {
    public var home: String
    /// The app's folder relative to the home folder: `AppSupport.relative`, or the Dev build's.
    public var supportRelative: String

    public init(home: String, supportRelative: String = AppSupport.relative) {
        self.home = home; self.supportRelative = supportRelative
    }

    public var support: String { home + "/" + supportRelative }
    /// The folders the Overview's Largest, Old and Duplicates read, written by the app when it reads them.
    public var readFoldersFile: String { support + "/Agents/read-folders.json" }
    /// The saved read of those folders.
    public var filesIndex: String { support + "/Index/files.ocfiles" }
    public var index: String { support + "/Index" }
    public var held: String { support + "/Held" }
    /// The journal of cleans (`CleanJournal`), written by the app's removal engine and Tune up.
    public var journal: String { support + "/" + CleanJournal.folderName }

    /// The folders the Overview's lists read, as the app last wrote them. Empty when none, or unreadable.
    public func readFolders() -> [String] {
        guard let d = Self.readSmall(readFoldersFile, max: 64 * 1024),
              let v = try? JSONDecoder().decode(ReadFoldersFile.self, from: d), v.schemaVersion == 1 else { return [] }
        return v.folders.filter { strictComponents($0).map { !$0.isEmpty } ?? false }.prefix(64).map { $0 }
    }

    /// Written by the app only.
    public func writeReadFolders(_ folders: [String]) throws {
        try RealHomeGuard.check(readFoldersFile)
        let dir = (readFoldersFile as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let d = try JSONEncoder().encode(ReadFoldersFile(schemaVersion: 1, folders: folders))
        try d.write(to: URL(fileURLWithPath: readFoldersFile), options: .atomic)
    }

    struct ReadFoldersFile: Codable { var schemaVersion: Int; var folders: [String] }

    /// Reads a regular file, not through a symlink, of at most `max` bytes. Nil otherwise.
    public static func readSmall(_ path: String, max: Int) -> Data? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size <= off_t(max) else { return nil }
        var d = Data(count: Int(st.st_size))
        let n = d.withUnsafeMutableBytes { read(fd, $0.baseAddress, Int(st.st_size)) }
        return n == Int(st.st_size) ? d : nil
    }
}
