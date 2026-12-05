// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation

extension RemovalEngine {
    /// The Apps engine's form of SPEC section 3 rule 1: the evidence that tied an item to its app is read again at
    /// the moment of removal. A name alone never passes. Returns why the item is refused, or nil.
    func appEvidence(_ place: AppPlace, item: PlanItem, canonical: String, parent: String, leaf: String) -> Finding? {
        guard let rules = env.appRules else { return Finding("noRule", "The app rules are not loaded.") }
        func refuse(_ why: String) -> Finding { Finding("notNamedByRule", why, data: [canonical]) }
        guard let owner = item.ownerBundleId, let ev = item.evidenceId, !owner.isEmpty, !ev.isEmpty else {
            return refuse("The plan does not say which app this belongs to.")
        }
        if rules.neverOffered(owner) || rules.neverOffered(ev) || rules.neverOffered(leaf) {
            return Finding("apple", "Apple's apps and their data are left alone.", data: [canonical])
        }
        // Never a person's own folder, a cloud folder or a dot-folder of the home folder, whatever a rule says.
        if AppsReader.outsideOfferedPlaces(canonical, home: home) {
            return Finding("denied", "The Apps tab never removes in a person's own folders, cloud folders or dot-folders.", data: [canonical])
        }
        let base = place.base.map { resolvedPath(home + "/" + $0) ?? (home + "/" + $0) }
        switch place.evidence {
        case .appBundle:
            let folders = rules.appFolderPaths(home: home).map { resolvedPath($0) ?? $0 }
            let grand = (parent as NSString).deletingLastPathComponent
            let inFolder = folders.contains(parent) || (folders.contains(grand) && !parent.hasSuffix(".app"))
            guard inFolder, leaf.hasSuffix(".app") else { return refuse("Not an app in an app folder.") }
            guard AppBundleReader.bundleId(of: canonical) == owner, owner == ev else {
                return refuse("The app's Info.plist no longer names the app that was shown.")
            }
            if lstatItem(canonical + "/Contents/Library/SystemExtensions").map({ $0.st_mode & S_IFMT == S_IFDIR }) == true,
               !((try? FileManager.default.contentsOfDirectory(atPath: canonical + "/Contents/Library/SystemExtensions")) ?? []).isEmpty {
                return Finding("systemExtension", "It has a system extension. Remove it in Finder, so macOS can turn the extension off.", data: [canonical])
            }
            return nil
        case .containerMetadata:
            guard parent == base else { return refuse("Not in the folder of containers.") }
            guard ContainerMetadata.identifier(canonical) == ev else { return refuse("The container's own record does not name the app.") }
            return nil
        case .groupEntitlement:
            guard parent == base, leaf == ev else { return refuse("Not the group the app's signature names.") }
            if let id = ContainerMetadata.identifier(canonical), id != ev { return refuse("The group's own record names another group.") }
            return nil
        case .identifierName:
            guard parent == base, (place.suffixes ?? []).contains(where: { leaf == ev + $0 }) else {
                return refuse("Its name is not exactly the app's identifier.")
            }
            return nil
        case .identifierByHost:
            guard parent == base, AppsReader.isByHost(leaf, id: ev) else { return refuse("Its name is not the app's identifier.") }
            return nil
        case .launchAgentNamesApp:
            guard parent == base, leaf.hasSuffix(".plist"), let f = LaunchAgentFacts.read(canonical) else {
                return refuse("Not a launch agent plist.")
            }
            // The plist must still name the app: its identifier, or (for an app already moved) the label shown.
            guard f.label == ev || f.associated.contains(owner) || f.label == owner else {
                return refuse("The launch agent no longer names the app.")
            }
            return nil
        case .launchAgentProgramGone:
            guard parent == base, leaf.hasSuffix(".plist"), let f = LaunchAgentFacts.read(canonical) else {
                return refuse("Not a launch agent plist.")
            }
            guard f.label == ev, BackgroundControl.isValidLabel(ev) else { return refuse("The launch agent's label is not the one shown.") }
            // Its program must still be gone: a program that came back belongs to an app that is installed again.
            guard f.bundleProgram == nil, let prog = f.program, BackgroundReader.programState(prog, home: home) == .missing else {
                return refuse("Its program is on this Mac again.")
            }
            return nil
        case .nameHint:
            return Finding("nameOnly", "Only its name matches the app. oort clean does not remove it; look at it yourself.", data: [canonical])
        }
    }
}
