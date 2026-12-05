// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// What Settings shows and changes (docs/SPEC.md section 9). Every change is saved through `Services.prefs` and
// applied at once to the models that use it. The preferences are read once here, so the page follows a change;
// their one definition is `Prefs` in the core.

import AppKit
import Foundation
import Observation
import OortCleanCore
import Security

@MainActor @Observable
public final class SettingsModel {
    @ObservationIgnored unowned let app: AppModel
    /// The keep and skip lists. The app's row menus add to the keep list here too ("Never Touch This").
    public let lists: PersonalListsModel

    public private(set) var junkTicks: [String: Bool]
    public private(set) var askBeforeClean: Bool
    public private(set) var scanAtOpen: Bool
    public private(set) var keepSavedMap: Bool
    public private(set) var appearance: Int
    public private(set) var agentsAnswer: Bool
    /// The offer's counts as last read, so the page follows "Set to zero".
    public private(set) var counts: [OfferEvent: Int] = [:]
    /// One line after "Forget what was scanned" or a change that deletes, until the next.
    public private(set) var scanNote: String?
    /// What "Check the signature of this copy" found. Nil until pressed.
    public private(set) var signature: String?
    /// Set by the app: puts the look on the app's windows. Nothing in tests or the renders.
    @ObservationIgnored public var applyAppearance: ((Int) -> Void)?

    var prefs: PreferenceStore { app.junk.services.prefs }
    var services: Services { app.junk.services }

    init(app: AppModel) {
        self.app = app
        let s = app.junk.services
        lists = PersonalListsModel(store: s.personalLists, home: s.home)
        junkTicks = s.prefs.get(Prefs.junkTicks)
        askBeforeClean = s.prefs.get(Prefs.askBeforeClean)
        scanAtOpen = s.prefs.get(Prefs.scanAtOpen)
        keepSavedMap = s.prefs.get(Prefs.keepSavedMap)
        appearance = s.prefs.get(Prefs.appearance)
        agentsAnswer = s.prefs.get(Prefs.agentsAnswer)
        duplicatesMin = s.prefs.get(Prefs.duplicatesMinMB)
        readCounts()
        // A change reaches the Overview, Junk and Files at once, without a relaunch.
        lists.onChange = { [weak app] skipChanged in Task { await app?.personalListsChanged(skipChanged: skipChanged) } }
    }

    // MARK: Cleaning

    /// One rule of Junk as Settings lists it.
    public struct RuleChoice: Identifiable, Equatable, Sendable {
        public var id: String
        public var group: String
        public var title: String
        /// The rule's own default, before the person's choice.
        public var ruleDefault: Bool
        public var why: String
    }

    /// The rules Junk offers, in the order of `rules.json`, grouped as the rules group them. A dummy Mac has no rule
    /// set: its rules come from Junk's own read, with the same ids.
    public var junkRules: [(group: String, rules: [RuleChoice])] {
        var list = services.rules.rules.map { RuleChoice(id: $0.id, group: $0.group, title: $0.title, ruleDefault: $0.tickedByDefault, why: $0.whyItRebuilds) }
        if list.isEmpty, let r = app.junk.baseReport {
            list = r.groups.map { RuleChoice(id: $0.ruleId, group: $0.group, title: $0.title, ruleDefault: $0.tickedByDefault, why: $0.whyItRebuilds) }
        }
        var out: [(group: String, rules: [RuleChoice])] = []
        for r in list {
            if let i = out.firstIndex(where: { $0.group == r.group }) { out[i].rules.append(r) } else { out.append((r.group, [r])) }
        }
        return out
    }

    public func ticksByDefault(_ r: RuleChoice) -> Bool {
        JunkTickDefaults.ticks(ruleId: r.id, ruleDefault: r.ruleDefault, overrides: junkTicks)
    }

    public func setTicksByDefault(_ r: RuleChoice, _ on: Bool) {
        app.junk.setDefaultTick(r.id, on, ruleDefault: r.ruleDefault)
        junkTicks = prefs.get(Prefs.junkTicks)
    }

    public func setAskBeforeClean(_ v: Bool) {
        prefs.set(Prefs.askBeforeClean, v)
        askBeforeClean = v
    }

    public var cleaningChanged: Bool {
        app.keepsRemoved != Prefs.keepRemoved.defaultValue || askBeforeClean != Prefs.askBeforeClean.defaultValue || !junkTicks.isEmpty
    }

    public func resetCleaning() {
        app.keepsRemoved = Prefs.keepRemoved.defaultValue
        setAskBeforeClean(Prefs.askBeforeClean.defaultValue)
        app.junk.resetDefaultTicks()
        junkTicks = prefs.get(Prefs.junkTicks)
    }

    /// Everything held from earlier cleans, in every tab: what "Free now" frees.
    public var held: [HeldClean] { app.junk.held + app.files.held + app.apps.held }
    public var heldBytes: Int64 { held.reduce(0) { $0 + $1.bytes } }

    /// Reads what is held now in every tab, for the Cleaning section.
    public func readHeld() async {
        await app.junk.loadHeld()
        await app.files.loadHeld()
        await app.apps.loadHeld()
    }

    /// "Free now": frees every held clean, each through its own tab's engine. Items under a keep entry stay held
    /// (SPEC rule 8).
    public func freeAllHeld() async {
        for h in app.junk.held { await app.junk.freeNow(h.folder) }
        for h in app.files.held { await app.files.freeNow(h.folder) }
        for h in app.apps.held { await app.apps.freeNow(h.folder) }
    }

    // MARK: Files

    public var largeMinMB: Int { Int(app.files.largeMin >> 20) }
    public func setLargeMinMB(_ v: Int) {
        prefs.set(Prefs.largeMinMB, v)
        app.files.largeMin = Int64(prefs.get(Prefs.largeMinMB)) << 20
    }

    public var oldAfterDays: Int { app.files.oldAfter.rawValue }
    public func setOldAfterDays(_ v: Int) {
        // FilesModel saves it as it changes (the Details segments change the same preference).
        if let o = FilesModel.OldAfter(rawValue: v) { app.files.oldAfter = o }
    }

    public var duplicatesMinMB: Int { duplicatesMin }
    private var duplicatesMin: Int = 1
    public func setDuplicatesMinMB(_ v: Int) {
        prefs.set(Prefs.duplicatesMinMB, v)
        duplicatesMin = prefs.get(Prefs.duplicatesMinMB)
        // Copies are compared again with the new size the next time Duplicates opens.
        if app.files.dupes != nil { app.files.closeDuplicates() }
    }

    public var listsHidden: Bool { app.files.listsHidden }
    public func setListsHidden(_ v: Bool) {
        prefs.set(Prefs.listHidden, v)
        app.files.listsHidden = v
    }

    public var filesChanged: Bool {
        largeMinMB != Prefs.largeMinMB.defaultValue || oldAfterDays != Prefs.oldAfterDays.defaultValue
            || duplicatesMinMB != Prefs.duplicatesMinMB.defaultValue || listsHidden != Prefs.listHidden.defaultValue
    }

    public func resetFiles() {
        setLargeMinMB(Prefs.largeMinMB.defaultValue)
        setOldAfterDays(Prefs.oldAfterDays.defaultValue)
        setDuplicatesMinMB(Prefs.duplicatesMinMB.defaultValue)
        setListsHidden(Prefs.listHidden.defaultValue)
    }

    // MARK: Scanning

    public func setScanAtOpen(_ v: Bool) {
        prefs.set(Prefs.scanAtOpen, v)
        scanAtOpen = v
    }

    /// Off deletes the saved Map at once; the running session saves nothing from then on.
    public func setKeepSavedMap(_ v: Bool) {
        prefs.set(Prefs.keepSavedMap, v)
        keepSavedMap = v
        if !v {
            services.forgetScans(false)
            scanNote = "The saved Map was deleted. The next launch reads the disk before it shows the Map."
        } else {
            scanNote = nil
        }
    }

    public var scanningChanged: Bool {
        scanAtOpen != Prefs.scanAtOpen.defaultValue || keepSavedMap != Prefs.keepSavedMap.defaultValue
    }

    public func resetScanning() {
        setScanAtOpen(Prefs.scanAtOpen.defaultValue)
        setKeepSavedMap(Prefs.keepSavedMap.defaultValue)
    }

    /// "Scan again": the Overview, and Junk's list, read afresh.
    public func scanAgain() async {
        scanNote = nil
        await app.readAgain()
    }

    public var canScanAgain: Bool { !app.overview.isScanning && app.junk.step == .none && app.junk.phase != .scanning }

    /// "Forget what was scanned": deletes the saved Map and the saved Files read. What is on screen stays until
    /// the next read; nothing on the disk outside the app's own folder is touched.
    public func forgetScans() {
        services.forgetScans(true)
        scanNote = "Forgotten. The next launch reads the disk afresh."
    }

    // MARK: Appearance

    public func setAppearance(_ v: Int) {
        prefs.set(Prefs.appearance, v)
        appearance = prefs.get(Prefs.appearance)
        applyAppearance?(appearance)
    }

    public var appearanceChanged: Bool { appearance != Prefs.appearance.defaultValue }
    public func resetAppearance() { setAppearance(Prefs.appearance.defaultValue) }

    /// The look for AppKit: nil follows the system.
    public static func nsAppearance(_ v: Int) -> NSAppearance? {
        switch v {
        case 1: NSAppearance(named: .aqua)
        case 2: NSAppearance(named: .darkAqua)
        default: nil
        }
    }

    // MARK: Agents

    public func setAgentsAnswer(_ v: Bool) {
        prefs.set(Prefs.agentsAnswer, v)
        agentsAnswer = v
    }

    public var agentsChanged: Bool { agentsAnswer != Prefs.agentsAnswer.defaultValue }
    public func resetAgents() { setAgentsAnswer(Prefs.agentsAnswer.defaultValue) }

    /// The one line that adds the server to Claude Code, as `docs/AGENTS-USE.md` gives it.
    public static let claudeLine = "claude mcp add --scope user --transport stdio oort-clean -- ~/.local/bin/oortclean mcp"
    /// The same for Codex.
    public static let codexLine = "codex mcp add oort-clean -- ~/.local/bin/oortclean mcp"

    public func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: oort

    public func setOffer(_ v: Bool) {
        prefs.set(Prefs.showOortOffer, v)
        app.files.offerEnabled = v
        if !v { app.files.closeOffer() }
    }

    public var oortChanged: Bool { app.files.offerEnabled != Prefs.showOortOffer.defaultValue }
    public func resetOort() { setOffer(Prefs.showOortOffer.defaultValue) }

    public func readCounts() {
        counts = Dictionary(uniqueKeysWithValues: OfferEvent.allCases.map { ($0, services.offerCounter.count($0)) })
    }

    public func resetCounts() {
        services.offerCounter.reset()
        readCounts()
    }

    /// The counts as plain words: "shown 3 times, pressed once".
    public var countsLine: String {
        func times(_ n: Int) -> String { n == 0 ? "never" : n == 1 ? "once" : n == 2 ? "twice" : "\(n) times" }
        let shown = counts[.shown] ?? 0, pressed = counts[.pressed] ?? 0
        return "Shown \(times(shown)), pressed \(times(pressed))."
    }

    // MARK: About

    /// The version and build of this copy, from its bundle. Nil outside a built app (tests, the renders).
    public static func version(_ bundle: Bundle = .main) -> String? {
        guard let v = bundle.infoDictionary?["CFBundleShortVersionString"] as? String else { return nil }
        let b = bundle.infoDictionary?["CFBundleVersion"] as? String
        return b.map { "\(v) (build \($0))" } ?? v
    }

    /// The source of this copy, as the README names it.
    public static let sourceURL = URL(string: "https://github.com/matyasrathonyi/oort-clean")!

    /// "Check the signature of this copy": who signed it and whether a notarisation ticket is there, read on this
    /// Mac with no network.
    public func checkSignature() {
        signature = Self.signatureLine(Bundle.main.bundleURL)
    }

    public static func signatureLine(_ url: URL) -> String {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else {
            return "This copy could not be read."
        }
        let offline = SecCSFlags(rawValue: 1 << 29) // kSecCSNoNetworkAccess (CSCommon.h): never the network
        guard SecStaticCodeCheckValidity(code, offline, nil) == errSecSuccess else {
            return "This copy is not signed, or its signature does not match its contents."
        }
        var info: CFDictionary?
        SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        let d = info as? [String: Any] ?? [:]
        let flags = (d[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        var who = "Signed ad hoc, with no developer identity."
        if flags & SecCodeSignatureFlags.adhoc.rawValue == 0,
           let certs = d[kSecCodeInfoCertificates as String] as? [SecCertificate], let leaf = certs.first,
           let name = SecCertificateCopySubjectSummary(leaf) as String? {
            who = "Signed by \(name)."
        }
        var req: SecRequirement?
        SecRequirementCreateWithString("notarized" as CFString, [], &req)
        let notarised = req.map { SecStaticCodeCheckValidity(code, offline, $0) == errSecSuccess } ?? false
        return who + (notarised ? " Notarised by Apple." : " Not notarised, as far as this Mac can tell without the network.")
    }
}
