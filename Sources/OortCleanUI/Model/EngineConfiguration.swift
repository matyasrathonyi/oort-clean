// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation
import OortCleanCore

/// How the app sets up the removal engine. The allowed roots come from the rules, never the whole home folder, and
/// the holding folder is a fixed place under Application Support (docs/SPEC.md, "The holding folder").
public enum EngineConfiguration {
    /// The holding folder, relative to the home folder. On the same volume as everything the rules name, outside
    /// every allowed root, and outside iCloud Drive and every File Provider folder.
    public static let holdingRelative = AppSupport.relative + "/Held"

    public static func holdingFolder(home: String) -> String { home + "/" + holdingRelative }

    /// The folders the rules may remove inside, as absolute paths, whether they exist or not. Only rules that move
    /// items name folders; rules that run their owner's command name none.
    public static func ruleRoots(rules: RuleSet, home: String) -> [String] {
        var out: [String] = []
        for r in rules.rules where r.action.kind == .moveToHolding {
            switch r.target.kind {
            case .childrenOf, .filesIn, .foldersMatching, .filesMatching:
                if let b = r.target.base { out.append(home + "/" + b) }
            case .projectArtifacts:
                out += (r.target.searchRoots ?? []).map { home + "/" + $0 }
            case .none, .chosenFiles:
                break
            }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    /// The rule roots that exist now, which is what the engine takes.
    public static func allowedRoots(rules: RuleSet, home: String) -> [String] {
        ruleRoots(rules: rules, home: home).filter { p in
            var st = stat()
            return lstat(p, &st) == 0 && (st.st_mode & S_IFMT == S_IFDIR || st.st_mode & S_IFMT == S_IFLNK)
        }
    }

    /// The engine of the person's own files: its allowed roots are the folders of the home folder that oort clean
    /// may look in (`FilesModel.engineRoots`), never the whole home folder (the engine refuses the home folder and
    /// every folder that holds it), and it accepts only the `chosenFiles` rule. Same holding folder as Junk, so the
    /// 7 days and the put-back work the same way.
    public static func filesEnvironment(roots: [String], home: String, rules: RuleSet, denyList: DenyList,
                                        liveState: LiveStateChecking?, holding: String? = nil) -> RemovalEnvironment {
        var env = RemovalEnvironment(allowedRoots: roots, holdingRoot: holding ?? holdingFolder(home: home), home: home,
                                     rules: rules, denyList: denyList, liveState: liveState, runner: RefusingCommandRunner())
        env.scope = .chosenFolders
        return env
    }

    /// Makes the holding folder, readable by this user only. Called once, before the first clean.
    public static func makeHoldingFolder(home: String) throws {
        let p = holdingFolder(home: home)
        try RealHomeGuard.check(p)
        try FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    /// The engine's environment for this Mac. `holding` is the real holding folder unless a test names another.
    public static func environment(home: String, rules: RuleSet, denyList: DenyList, liveState: LiveStateChecking?,
                                   runner: CommandRunner, holding: String? = nil) -> RemovalEnvironment {
        RemovalEnvironment(allowedRoots: allowedRoots(rules: rules, home: home),
                           holdingRoot: holding ?? holdingFolder(home: home), home: home, rules: rules,
                           denyList: denyList, liveState: liveState, runner: runner)
    }
}
