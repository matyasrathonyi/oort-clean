// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation

/// Reads the whole-volume Overview the way the app does: the volume's facts, a scan of the volume that does not
/// enter the folders macOS guards with a prompt, the local snapshots, and the four bands. Read-only.
public enum OverviewReader {
    /// The scan root and the options the app's Overview scan uses for a home folder.
    public static func scanSetup(home: String, volume: VolumeFacts, threads: Int = ScanOptions().threads,
                                 fullDiskAccess: Bool = ProtectedPlaces.fullDiskAccessGranted(),
                                 allowed: [String] = []) -> (root: String, options: ScanOptions) {
        let root = volume.mountPoint
        // The home folder as the scan sees it: on the data volume it sits under the volume's mount point.
        let homeInScan = root == "/" || home.hasPrefix(root + "/") ? home : root + home
        var opts = ScanOptions()
        opts.threads = threads
        opts.avoid = ProtectedPlaces.toAvoid(home: homeInScan, fullDiskAccess: fullDiskAccess, allowed: allowed)
        opts.enterLibraries = fullDiskAccess
        return (root, opts)
    }

    /// Builds the Overview from a finished scan.
    public static func build(home: String, volume: VolumeFacts, scan: ScanResult, runner: CommandRunner = ProcessCommandRunner(),
                             skipped: [String] = [], fullDiskAccess: Bool = ProtectedPlaces.fullDiskAccessGranted(),
                             cachedSnapshots: Bool = true) -> Overview {
        let lists = SnapshotProbe.read(volumeMountPoint: volume.mountPoint, runner: runner, home: home, cached: cachedSnapshots)
        let inputs = SystemDataInputs(snapshots: lists.timeMachine, apfsSnapshots: lists.apfs, swapUsed: swapUsedBytes(),
                                      skipped: skipped, fullDiskAccess: fullDiskAccess)
        return OverviewBuilder.build(volume: volume, snapshots: lists.timeMachine, scan: scan, home: home, systemData: inputs)
    }

    /// Reads it all in one call.
    public static func read(home: String, threads: Int = ScanOptions().threads) throws -> Overview {
        let volume = try VolumeFacts.read(path: home)
        let (root, opts) = scanSetup(home: home, volume: volume, threads: threads)
        return build(home: home, volume: volume, scan: Scanner(options: opts).scan(root))
    }
}
