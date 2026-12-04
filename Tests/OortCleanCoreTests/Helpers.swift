// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation
@testable import OortCleanCore

/// A temporary folder the test makes and removes. Every removal test works only inside one.
final class TempDir {
    let path: String

    init() {
        let base = (NSTemporaryDirectory() as NSString).appendingPathComponent("oortclean-tests")
        mkdir(base, 0o755)
        let p = base + "/" + UUID().uuidString
        mkdir(p, 0o755)
        // Resolved, because /var is a symlink to /private/var.
        path = resolvedPath(p)!
    }

    deinit {
        // Restore permissions a test may have taken away, then remove the tree. Only inside this folder.
        _ = try? FileManager.default.subpathsOfDirectory(atPath: path).forEach { chmod(path + "/" + $0, 0o755) }
        chmod(path, 0o755)
        try? FileManager.default.removeItem(atPath: path)
    }

    @discardableResult
    func mkdirs(_ rel: String) -> String {
        let p = path + "/" + rel
        try! FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true)
        return p
    }

    @discardableResult
    func write(_ rel: String, bytes: Int = 100, byte: UInt8 = 0x61) -> String {
        let p = path + "/" + rel
        try! FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: p, contents: Data(repeating: byte, count: bytes))
        return p
    }

    func setOld(_ rel: String, days: Double) {
        let t = Date().addingTimeInterval(-days * 86_400)
        try! FileManager.default.setAttributes([.modificationDate: t], ofItemAtPath: path + "/" + rel)
    }
}

/// Live state with fixed answers. `nil` fields mean "cannot tell".
struct FakeLiveState: LiveStateChecking {
    var running: [String]? = []
    var openPaths: [String]? = []
    func runningMatches(bundleIds: [String], processNames: [String]) -> [String]? {
        guard let running else { return nil }
        return running.filter { bundleIds.contains($0) || processNames.contains($0) }
    }
    func openHolders(of path: String) -> [String]? {
        guard let openPaths else { return nil }
        return openPaths.filter { isSameOrUnder($0, path) }.map { "fake (\($0))" }
    }
}

/// Records calls and runs nothing.
final class FakeRunner: CommandRunner, @unchecked Sendable {
    struct Call: Equatable { var executable: String; var arguments: [String]; var environment: [String: String] }
    private let lock = NSLock()
    private var _calls: [Call] = []
    let answer: @Sendable (String, [String]) -> CommandResult
    init(answer: @escaping @Sendable (String, [String]) -> CommandResult = { _, _ in CommandResult(status: 0, stdout: "", stderr: "") }) {
        self.answer = answer
    }
    var calls: [Call] { lock.lock(); defer { lock.unlock() }; return _calls }
    func run(executable: String, arguments: [String], environment: [String: String]) throws -> CommandResult {
        lock.lock(); _calls.append(Call(executable: executable, arguments: arguments, environment: environment)); lock.unlock()
        return answer(executable, arguments)
    }
}

/// A fake home with a cache folder, a holding folder next to it, and helpers to build plans.
final class Sandbox {
    let tmp = TempDir()
    let home: String
    let caches: String
    let holding: String
    let rules: RuleSet
    let deny: DenyList

    init() {
        home = tmp.mkdirs("home")
        caches = tmp.mkdirs("home/Library/Caches")
        holding = tmp.mkdirs("holding")
        rules = try! RuleLoader.loadBundled()
        deny = try! DenyList.loadBundled()
    }

    func env(live: LiveStateChecking? = FakeLiveState(), runner: CommandRunner = FakeRunner(),
             roots: [String]? = nil, rules: RuleSet? = nil,
             deviceOf: @escaping @Sendable (String) -> Int32? = RemovalEnvironment.realDevice) -> RemovalEnvironment {
        RemovalEnvironment(allowedRoots: roots ?? [caches], holdingRoot: holding, home: home, rules: rules ?? self.rules,
                           denyList: deny, liveState: live, runner: runner, deviceOf: deviceOf)
    }

    func engine(live: LiveStateChecking? = FakeLiveState(), runner: CommandRunner = FakeRunner(),
                deviceOf: @escaping @Sendable (String) -> Int32? = RemovalEnvironment.realDevice) -> RemovalEngine {
        try! RemovalEngine(env(live: live, runner: runner, deviceOf: deviceOf))
    }

    /// A plan item for a path as it is now, under the user-caches rule.
    func item(_ path: String, rule: String = "user-caches") -> PlanItem {
        let st = lstatItem(path)!
        return PlanItem(ruleId: rule, path: path, identity: ItemIdentity(st), allocated: Int64(st.st_blocks) * 512)
    }

    func plan(_ items: [PlanItem], commands: [PlanCommand] = []) -> CleanPlan {
        CleanPlan(rulesVersion: rules.rulesVersion, denyListVersion: deny.listVersion, home: home, items: items, commands: commands)
    }
}

func exists(_ p: String) -> Bool { lstatItem(p) != nil }
func contents(_ p: String) -> Data? { FileManager.default.contents(atPath: p) }
func reasons(_ r: RemovalReport, _ i: Int = 0) -> [String] { r.items[i].reasons.map(\.code) }
