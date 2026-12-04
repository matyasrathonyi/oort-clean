// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin

public enum IOPolicyError: Error, CustomStringConvertible {
    case couldNotSet(String)
    case notApplied(Int32)

    public var description: String {
        switch self {
        case .couldNotSet(let s): return "could not stop cloud downloads: \(s)"
        case .notApplied(let v): return "cloud download policy is \(v), expected off"
        }
    }
}

/// Stops this process, and the children it starts, from downloading a cloud-only file or folder.
/// See setiopolicy_np(3), IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES. Call it before any scan.
/// It throws if the policy could not be set, and callers must then not scan.
public func forbidCloudDownloads() throws {
    let rc = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS,
                            IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    if rc != 0 { throw IOPolicyError.couldNotSet(errnoText(errno)) }
    let now = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS)
    if now != IOPOL_MATERIALIZE_DATALESS_FILES_OFF { throw IOPolicyError.notApplied(now) }
}

/// True when the no-download policy is set for this process.
public func cloudDownloadsForbidden() -> Bool {
    getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS)
        == IOPOL_MATERIALIZE_DATALESS_FILES_OFF
}

/// Raises the open file limit so worker threads do not run out of descriptors.
public func raiseOpenFileLimit() {
    var rl = rlimit()
    getrlimit(RLIMIT_NOFILE, &rl)
    rl.rlim_cur = min(rl.rlim_max, 10240)
    setrlimit(RLIMIT_NOFILE, &rl)
}
