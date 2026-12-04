// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation

public struct CommandResult: Sendable, Equatable {
    public var status: Int32
    public var stdout: String
    public var stderr: String
    public init(status: Int32, stdout: String, stderr: String) {
        self.status = status; self.stdout = stdout; self.stderr = stderr
    }
}

/// Runs an external tool. The removal engine and the matcher only ever run tools through a runner they are
/// given, so tests pass a fake and never start the real tool.
public protocol CommandRunner: Sendable {
    /// `executable` is an absolute path. `arguments` are passed as they are, with no shell.
    func run(executable: String, arguments: [String], environment: [String: String]) throws -> CommandResult
}

public enum CommandError: Error, CustomStringConvertible {
    case notAbsolute(String)
    case launchFailed(String)
    public var description: String {
        switch self {
        case .notAbsolute(let s): return "executable is not an absolute path: \(s)"
        case .launchFailed(let s): return "could not start the tool: \(s)"
        }
    }
}

/// Runs a tool with Foundation's Process. No shell, a fixed environment, standard input closed.
public struct ProcessCommandRunner: CommandRunner {
    public init() {}

    public func run(executable: String, arguments: [String], environment: [String: String]) throws -> CommandResult {
        guard executable.hasPrefix("/") else { throw CommandError.notAbsolute(executable) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        p.environment = environment
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { throw CommandError.launchFailed("\(error)") }
        // Read both pipes before waiting, so a full pipe cannot block the child.
        let errData = ReadBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            errData.set(err.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        p.waitUntilExit()
        return CommandResult(status: p.terminationStatus,
                             stdout: String(decoding: outData, as: UTF8.self),
                             stderr: String(decoding: errData.get(), as: UTF8.self))
    }
}

private final class ReadBox: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()
    func set(_ d: Data) { lock.lock(); data = d; lock.unlock() }
    func get() -> Data { lock.lock(); defer { lock.unlock() }; return data }
}

/// The environment every tool runs with: a fixed PATH and the given home. Nothing else is inherited.
public func pinnedEnvironment(home: String, extraPathDirs: [String] = []) -> [String: String] {
    let path = (extraPathDirs + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")
    return ["PATH": path, "HOME": home, "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8"]
}
