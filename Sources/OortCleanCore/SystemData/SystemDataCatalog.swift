// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation

/// A place a cause measures: a folder relative to the home folder or to the volume's root, or the children of such
/// a folder whose names match.
public struct SystemDataPlaceSpec: Sendable, Equatable {
    public enum Base: Sendable, Equatable { case home, root }
    public enum Match: Sendable, Equatable {
        /// Children whose name starts with the first string and ends with the second ("" for any end).
        case name(prefix: String, suffix: String)
        /// Children whose name contains the string.
        case contains(String)
        /// Children whose name starts with "." (hidden folders), except the names given.
        case hidden(except: [String])
        /// Visible children, except the names given.
        case visible(except: [String])
    }
    public var base: Base
    /// The folder, relative to the base, with no leading slash. "" is the base itself.
    public var rel: String
    /// Nil: the folder itself. Otherwise: its matching children.
    public var match: Match?

    public static func home(_ rel: String, _ match: Match? = nil) -> SystemDataPlaceSpec { .init(base: .home, rel: rel, match: match) }
    public static func root(_ rel: String, _ match: Match? = nil) -> SystemDataPlaceSpec { .init(base: .root, rel: rel, match: match) }
}

/// One entry of the catalog: a cause with its words, its action and its places.
public struct SystemDataCauseSpec: Sendable {
    public var id: String
    public var name: String
    public var what: String
    public var reclaims: String
    public var action: SystemDataAction
    public var storageSettings: String?
    public var source: String
    public var places: [SystemDataPlaceSpec]
}

/// The causes oort clean names, with how each is measured. Each one is in `docs/SYSTEM-DATA.md` with its public
/// sources. Every place is read from the Overview's own scan, so naming a cause opens no folder and raises no prompt.
public enum SystemDataCatalog {
    /// System Settings panes, by the identifiers of their extensions in `/System/Library/ExtensionKit/Extensions`
    /// on macOS 27.2 (read 2026-12-05, `docs/SYSTEM-DATA.md`).
    public enum Pane {
        public static let softwareUpdate = "x-apple.systempreferences:com.apple.Software-Update-Settings.extension"
        public static let timeMachine = "x-apple.systempreferences:com.apple.Time-Machine-Settings.extension"
        public static let spotlight = "x-apple.systempreferences:com.apple.Spotlight-Settings.extension"
        public static let storage = "x-apple.systempreferences:com.apple.settings.Storage"
    }

    /// The person's own files: the visible folders of the home folder (not Library), and the Trash.
    public static let yourFiles: [SystemDataPlaceSpec] = [.home("", .visible(except: ["Library"])), .home(".Trash")]
    /// Apps. The macOS installers inside are a cause of their own and are taken out.
    public static let apps: [SystemDataPlaceSpec] = [.root("Applications"), .home("Applications")]

    public static let snapshotsId = "snapshots"

    public static let causes: [SystemDataCauseSpec] = [
        .init(id: snapshotsId, name: "Local snapshots",
              what: "Copies of the disk as it was at a moment, kept by Time Machine and by macOS updates.",
              reclaims: "Yes. macOS deletes them as they age, after about 24 hours, or sooner when it needs the space.",
              action: .init(kind: .none, label: "Nothing to do. macOS frees this space by itself when it is needed."),
              storageSettings: nil,
              source: "tmutil listlocalsnapshots and diskutil apfs listSnapshots list them. macOS gives no app their size.",
              places: []),
        .init(id: "macosUpdates", name: "macOS updates and installers",
              what: "A macOS update downloaded and waiting, or a macOS installer app.",
              reclaims: "A staged update, yes: macOS clears it when space is needed. An installer app stays until you delete it.",
              action: .init(kind: .settings, label: "Open Software Update", target: Pane.softwareUpdate),
              storageSettings: nil,
              source: "The scan's sizes of the update folders in /System/Library/AssetsV2, /Library/Updates, /macOS Install Data and Install macOS apps.",
              places: [.root("System/Library/AssetsV2", .name(prefix: "com_apple_MobileAsset_MacSoftwareUpdate", suffix: "")),
                       .root("System/Library/AssetsV2", .name(prefix: "com_apple_MobileAsset_MacSplatSoftwareUpdate", suffix: "")),
                       .root("Library/Updates"), .root("macOS Install Data"),
                       .root("Applications", .name(prefix: "Install macOS", suffix: ".app"))]),
        .init(id: "sleepImage", name: "Sleep image",
              what: "Where macOS keeps a copy of memory so the Mac can sleep safely.",
              reclaims: "No. macOS keeps it while the Mac sleeps this way.",
              action: .init(kind: .none, label: "Nothing to do. This is normal."),
              storageSettings: nil,
              source: "The scan's size of /private/var/vm.",
              places: [.root("private/var/vm")]),
        .init(id: "cachesAndLogs", name: "Caches and logs",
              what: "Files apps and macOS keep to work faster, and records of what they did.",
              reclaims: "Partly. macOS clears caches and logs that are safe to delete when space is needed.",
              action: .init(kind: .junk, label: "Open Junk"),
              storageSettings: nil,
              source: "The scan's sizes of ~/Library/Caches, ~/Library/Logs, /Library/Caches, /Library/Logs and /private/var/log.",
              places: [.home("Library/Caches"), .home("Library/Logs"), .root("Library/Caches"), .root("Library/Logs"),
                       .root("private/var/log")]),
        .init(id: "developer", name: "Xcode and simulators",
              what: "Xcode's build data, device support and simulators, and simulator runtimes.",
              reclaims: "No. They stay until Xcode or you remove them.",
              action: .init(kind: .junk, label: "Open Junk"),
              storageSettings: "Developer, for part of it",
              source: "The scan's sizes of ~/Library/Developer, /Library/Developer/CoreSimulator and the simulator runtimes in /System/Library/AssetsV2.",
              places: [.home("Library/Developer"), .root("Library/Developer/CoreSimulator"),
                       .root("System/Library/AssetsV2", .contains("SimulatorRuntime"))]),
        .init(id: "virtualMachines", name: "Virtual machines and containers",
              what: "Disk images of virtual machines and of container tools such as Docker. Each can be tens of gigabytes.",
              reclaims: "No. They stay until you delete them in the app that made them.",
              action: .init(kind: .none, label: "Delete a machine or image you no longer need in the app that made it."),
              storageSettings: nil,
              source: "The scan's sizes of the default folders of Docker Desktop, UTM, Parallels Desktop, Tart and OrbStack, large files by their private size.",
              places: [.home("Library/Containers/com.docker.docker"), .home("Library/Containers/com.utmapp.UTM"),
                       .home("Parallels"), .home(".tart"),
                       .home("Library/Group Containers/HUAQ24HBR6.dev.orbstack")]),
        .init(id: "deviceBackups", name: "iPhone and iPad backups",
              what: "Backups of devices made with this Mac, and their software updates.",
              reclaims: "No. They stay until you delete them.",
              action: .init(kind: .openApp, label: "Open Finder, then the device, then Manage Backups", target: "com.apple.finder"),
              storageSettings: "iOS Files",
              source: "The scan's sizes of ~/Library/Application Support/MobileSync/Backup and the software update folders in ~/Library/iTunes.",
              places: [.home("Library/Application Support/MobileSync/Backup"),
                       .home("Library/iTunes", .name(prefix: "", suffix: "Software Updates"))]),
        .init(id: "mail", name: "Mail",
              what: "Mail's messages and attachments stored on this Mac.",
              reclaims: "No. It stays until the messages are deleted.",
              action: .init(kind: .openApp, label: "Open Mail", target: "com.apple.mail"),
              storageSettings: "Mail",
              source: "The scan's size of ~/Library/Mail. It needs Full Disk Access.",
              places: [.home("Library/Mail"), .home("Library/Containers/com.apple.mail")]),
        .init(id: "messages", name: "Messages",
              what: "Messages and their attachments stored on this Mac.",
              reclaims: "Only when Messages is set to keep messages for 30 days or a year.",
              action: .init(kind: .openApp, label: "Open Messages", target: "com.apple.MobileSMS"),
              storageSettings: "Messages",
              source: "The scan's size of ~/Library/Messages. It needs Full Disk Access.",
              places: [.home("Library/Messages")]),
        .init(id: "spotlight", name: "Spotlight index",
              what: "The index that makes Spotlight search fast.",
              reclaims: "macOS manages it.",
              action: .init(kind: .none, label: "Nothing to do. This is normal."),
              storageSettings: nil,
              source: "The scan's sizes of /.Spotlight-V100, /private/var/db/Spotlight-V100 and ~/Library/Metadata/CoreSpotlight. Only an administrator can read most of it.",
              places: [.root(".Spotlight-V100"), .root("private/var/db/Spotlight-V100"), .home("Library/Metadata/CoreSpotlight")]),
        .init(id: "appContainers", name: "App data in containers",
              what: "Data that apps keep in their own sandboxed folders.",
              reclaims: "No. It stays while the app is installed, and often after.",
              action: .init(kind: .apps, label: "Open Apps"),
              storageSettings: "Applications, for apps that are installed",
              source: "The scan's sizes of ~/Library/Containers and ~/Library/Group Containers. They need Full Disk Access.",
              places: [.home("Library/Containers"), .home("Library/Group Containers")]),
        .init(id: "appSupport", name: "App support files",
              what: "Files apps keep to run: settings, databases, downloaded parts.",
              reclaims: "No. It stays while the app is installed, and often after.",
              action: .init(kind: .apps, label: "Open Apps"),
              storageSettings: "Applications, for apps that are installed",
              source: "The scan's sizes of ~/Library/Application Support and /Library/Application Support.",
              places: [.home("Library/Application Support"), .root("Library/Application Support")]),
        .init(id: "hiddenFolders", name: "Tool data in hidden folders",
              what: "Folders whose names start with a dot in your home folder, kept by developer tools and agents.",
              reclaims: "No. Each tool keeps its own.",
              action: .init(kind: .junk, label: "Open Junk"),
              storageSettings: nil,
              source: "The scan's sizes of the folders in your home folder whose names start with a dot, except the Trash.",
              places: [.home("", .hidden(except: [".Trash"]))]),
    ]
}
