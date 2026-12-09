// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// What Settings shows and changes (docs/SPEC.md section 9). Every change is saved through `Services.prefs` and
// applied at once to the models that use it. The preferences are read once here, so the page follows a change;
// their one definition is `Prefs` in the core.

import AppKit
import Foundation
import Observation
import OortCleanCore
import OortCleanMenu
import Security

@MainActor @Observable
public final class SettingsModel {
    @ObservationIgnored unowned let app: AppModel
    /// The keep and skip lists. The app's row menus add to the keep list here too ("Never Touch This").
    public let lists: PersonalListsModel
    /// The updater About shows when it is not the app's own (`Updates.shared`): the renders give a sample one, so
    /// the alignment pass reaches its rows. Nil in the app.
    public var updates: Updates?

    public private(set) var junkTicks: [String: Bool]
    public private(set) var askBeforeClean: Bool
    public private(set) var scanAtOpen: Bool
    public private(set) var keepSavedMap: Bool
    public private(set) var appearance: Int
    public private(set) var agentsAnswer: Bool
    public private(set) var menuBar: Bool
    public private(set) var menuBarFreeSpace: Bool
    public private(set) var lowDiskReminder: Bool
    public private(set) var lowDiskGB: Int
    /// The login item's state as macOS reports it, read when Settings shows and, with a switch on, at launch
    /// (`menuAgentAtLaunch`). Nil until read.
    public private(set) var menuAgentState: MenuAgentControl.State?
    /// What macOS answered when it refused to register the menu bar part, until the next change.
    public private(set) var menuBarRefusal: String?
    /// macOS refused to remove the login item: the switch stays on, and the line offers Login Items.
    public private(set) var menuBarRemoveRefused = false
    /// The summary last saved for the menu bar part, so an unchanged one is not written again.
    @ObservationIgnored var savedMenuSummary: MenuSummary?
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
        menuBar = s.prefs.get(Prefs.menuBar)
        menuBarFreeSpace = s.prefs.get(Prefs.menuBarFreeSpace)
        lowDiskReminder = s.prefs.get(Prefs.lowDiskReminder)
        lowDiskGB = s.prefs.get(Prefs.lowDiskGB)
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
        /// The person's own data (`Rule.ownData`): never ticked by default, whatever is chosen here.
        public var ownData: Bool = false
        /// Why this rule's default cannot be changed, or nil.
        public var fixedReason: String? { JunkTickDefaults.fixedReason(ruleId: id, ownData: ownData) }
    }

    /// The rules Junk offers, in the order of `rules.json`, grouped as the rules group them. A dummy Mac has no rule
    /// set: its rules come from Junk's own read, with the same ids.
    public var junkRules: [(group: String, rules: [RuleChoice])] {
        var list = services.rules.rules.map { RuleChoice(id: $0.id, group: $0.group, title: $0.title, ruleDefault: $0.tickedByDefault,
                                                         why: $0.whyItRebuilds, ownData: $0.ownData == true) }
        if list.isEmpty, let r = app.junk.baseReport {
            list = r.groups.map { RuleChoice(id: $0.ruleId, group: $0.group, title: $0.title, ruleDefault: $0.tickedByDefault,
                                             why: $0.whyItRebuilds, ownData: $0.ownData == true) }
        }
        var out: [(group: String, rules: [RuleChoice])] = []
        for r in list {
            if let i = out.firstIndex(where: { $0.group == r.group }) { out[i].rules.append(r) } else { out.append((r.group, [r])) }
        }
        return out
    }

    public func ticksByDefault(_ r: RuleChoice) -> Bool {
        JunkTickDefaults.ticks(ruleId: r.id, ruleDefault: r.ruleDefault, overrides: junkTicks, ownData: r.ownData)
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
    /// What can be put back. What could not finish deleting is never counted here (`notDeletedBytes`).
    public var heldBytes: Int64 { held.reduce(0) { $0 + $1.bytes } }
    /// Cleans that hold something that can be put back.
    public var heldCleans: Int { held.filter { !$0.entries.isEmpty }.count }
    /// What could not finish deleting: never put back.
    public var notDeletedBytes: Int64 { held.reduce(0) { $0 + $1.notDeletedBytes } }
    /// How many items could not finish deleting.
    public var notDeletedCount: Int { held.reduce(0) { $0 + $1.notDeleted.count } }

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

    /// "Free now" on the row of what could not finish deleting: tries those deletes again, frees nothing held.
    public func freeNotDeleted() async {
        for h in app.junk.held where !h.notDeleted.isEmpty { await app.junk.freeNow(h.folder, onlyNotDeleted: true) }
        for h in app.files.held where !h.notDeleted.isEmpty { await app.files.freeNow(h.folder, onlyNotDeleted: true) }
        for h in app.apps.held where !h.notDeleted.isEmpty { await app.apps.freeNow(h.folder, onlyNotDeleted: true) }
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
        // Open Duplicates compares its copies again with the new size.
        let f = app.files
        f.menuTask = Task { await f.compareAgain() }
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
            scanNote = scanAtOpen ? "The saved Map was deleted. The next launch reads the disk before it shows the Map."
                : "The saved Map was deleted."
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

    /// "Scan again": the Overview, Junk's list and the apps read afresh, as the Overview's "Scan again" reads them.
    public func scanAgain() async {
        scanNote = nil
        await app.scanAgain()
    }

    public var canScanAgain: Bool { !app.isScanning && app.junk.step == .none }

    /// "Forget what was scanned": deletes the saved Map and the saved Files read. What is on screen stays until
    /// the next read; nothing on the disk outside the app's own folder is touched.
    public func forgetScans() {
        services.forgetScans(true)
        scanNote = "Forgotten. The next scan reads the disk afresh."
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

    // MARK: Menu bar (docs/MENU-BAR.md)

    /// "Show in the menu bar". On: the switch is saved first, so the menu bar part finds it on when it starts, then
    /// macOS registers it as a login item, which starts it now and at every login. Off: it is told; with the
    /// reminder off too, it quits and is unregistered. Nothing of this happens before the person turns a switch on.
    public func setMenuBar(_ v: Bool) {
        let was = needsAgent
        prefs.set(Prefs.menuBar, v)
        menuBar = v
        // A refusal leaves the switch as it was: on when macOS did not add it, still on when macOS did not remove it.
        if follow(was: was) {
            if v { saveMenuSummary(force: true) } else { removeMenuSummary() }
        } else {
            prefs.set(Prefs.menuBar, !v); menuBar = !v
            afterRefusal()
        }
    }

    /// "Remind me when the disk is nearly full" (docs/MENU-BAR.md): the same menu bar part, with or without its
    /// icon. Turning it on is what lets the menu bar part ask macOS for notifications; never before.
    public func setLowDiskReminder(_ v: Bool) {
        let was = needsAgent
        prefs.set(Prefs.lowDiskReminder, v)
        lowDiskReminder = v
        if !follow(was: was) { prefs.set(Prefs.lowDiskReminder, !v); lowDiskReminder = !v; afterRefusal() }
    }

    /// The threshold: below this much free space the reminder tells, once.
    public func setLowDiskGB(_ v: Int) {
        prefs.set(Prefs.lowDiskGB, v)
        lowDiskGB = prefs.get(Prefs.lowDiskGB)
        services.menuAgent.tell()
    }

    /// A switch put back on after macOS kept the login item: the running part is told, and the state read again.
    private func afterRefusal() {
        guard menuBarRemoveRefused else { return }
        services.menuAgent.tell()
        readMenuAgent()
    }

    /// The menu bar part runs while either switch is on.
    public var needsAgent: Bool { menuBar || lowDiskReminder }

    /// Registers the menu bar part when a switch made it needed, tells it when it already runs, and unregisters it
    /// when no switch needs it. False when macOS refused to register or to unregister it; the caller puts its switch
    /// back (`afterRefusal`).
    private func follow(was: Bool) -> Bool {
        let agent = services.menuAgent
        menuBarRefusal = nil
        menuBarRemoveRefused = false
        defer { if needsAgent { lookAgain(after: 3) } else { readMenuAgent() } }
        switch (was, needsAgent) {
        case (false, true):
            do {
                try agent.set(true)
                // macOS starts it now; reading at once could find it not started yet, so look again shortly.
                menuAgentState = .on
                return true
            } catch {
                menuBarRefusal = "macOS did not add it: \(error.localizedDescription)"
                return false
            }
        case (true, false):
            agent.tell()
            do { try agent.set(false) } catch {
                // Still registered: say so, and keep the switch on. Only a state macOS reports as gone counts as off.
                let s = agent.state()
                if s == .off || s == .missing { return true }
                menuBarRefusal = "macOS did not remove it from Login Items, so it can still start at login."
                menuBarRemoveRefused = true
                return false
            }
            return true
        default:
            agent.tell()
            return true
        }
    }

    /// "Show the free space beside the icon": the running menu bar part follows at once.
    public func setMenuBarFreeSpace(_ v: Bool) {
        prefs.set(Prefs.menuBarFreeSpace, v)
        menuBarFreeSpace = v
        services.menuAgent.tell()
    }

    public var menuBarChanged: Bool {
        menuBar != Prefs.menuBar.defaultValue || menuBarFreeSpace != Prefs.menuBarFreeSpace.defaultValue
            || lowDiskReminder != Prefs.lowDiskReminder.defaultValue || lowDiskGB != Prefs.lowDiskGB.defaultValue
    }

    public func resetMenuBar() {
        setMenuBarFreeSpace(Prefs.menuBarFreeSpace.defaultValue)
        if lowDiskGB != Prefs.lowDiskGB.defaultValue { setLowDiskGB(Prefs.lowDiskGB.defaultValue) }
        if lowDiskReminder != Prefs.lowDiskReminder.defaultValue { setLowDiskReminder(Prefs.lowDiskReminder.defaultValue) }
        if menuBar != Prefs.menuBar.defaultValue { setMenuBar(Prefs.menuBar.defaultValue) }
    }

    /// Reads the login item's state from macOS. Called when Settings shows.
    public func readMenuAgent() {
        let agent = services.menuAgent
        menuAgentState = needsAgent ? agent.state() : nil
    }

    public func openLoginItems() { services.menuAgent.openLoginItems() }

    /// The fix the problem line offers: Login Items when macOS turned it off there, else register it afresh (off,
    /// then on), which starts it again. When the app was replaced since it was registered, macOS keeps the old
    /// record, refuses one start, and drops the record about 10 s later; so if it is still not running then, it is
    /// registered afresh once more, without a second press.
    public func fixMenuAgent() {
        if menuAgentState == .needsApproval || menuBarRemoveRefused { openLoginItems(); return }
        reRegister()
        menuAgentRetry?.cancel()
        menuAgentRetry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.menuAgentRetryAfter))
            guard let self, !Task.isCancelled, self.needsAgent else { return }
            self.readMenuAgent()
            if self.menuAgentState == .stopped { self.reRegister() }
        }
    }

    /// Seconds before "Start again" tries once more; macOS dropped a stale record after about 10 s in a guest.
    nonisolated static let menuAgentRetryAfter: Double = 12
    @ObservationIgnored private var menuAgentRetry: Task<Void, Never>?

    private func reRegister() {
        let agent = services.menuAgent
        try? agent.set(false)
        do { try agent.set(true); menuAgentState = .on; lookAgain(after: 3) } catch {
            menuBarRefusal = "macOS did not add it: \(error.localizedDescription)"
        }
    }

    /// At the app's launch, once (docs/MENU-BAR.md, "After an update"): with a menu bar switch on, gets this build's
    /// menu bar part running (`MenuAgentControl.atLaunch`). A refusal shows on the line under the switch. Nothing
    /// happens while both switches are off. `wait` is the pause before the state is read again; tests give none.
    public func menuAgentAtLaunch(wait: (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }) async {
        guard needsAgent, !menuAgentLaunchDone else { return }
        menuAgentLaunchDone = true
        let out = await services.menuAgent.atLaunch(wait: wait)
        guard needsAgent else { return }
        switch out {
        case .refused(let why): menuBarRefusal = "macOS did not add it: \(why)"; readMenuAgent()
        case .restarted: menuAgentState = .on; lookAgain(after: 3)
        case .current, .left: readMenuAgent()
        }
    }

    @ObservationIgnored private var menuAgentLaunchDone = false

    private func lookAgain(after seconds: Double) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, self.needsAgent else { return }
            self.readMenuAgent()
        }
    }

    /// A line under the switch when what macOS reports differs from the switch, with what the person can do.
    public var menuBarProblem: (text: String, fix: String?)? {
        if let menuBarRefusal { return (menuBarRefusal, menuBarRemoveRefused ? "Open Login Items" : nil) }
        guard needsAgent, let s = menuAgentState else { return nil }
        switch s {
        case .on: return nil
        case .needsApproval: return ("Turned off in System Settings, Login Items.", "Open Login Items")
        case .off: return ("Not set to start at login.", "Turn on again")
        case .stopped: return ("Not running now.", "Start again")
        case .missing: return ("This copy of oort clean has no menu bar part.", nil)
        }
    }

    /// Saves the figures the menu bar part shows, while its switch is on and only when they changed.
    func saveMenuSummary(force: Bool = false) {
        guard menuBar, let path = services.menuSummaryPath, let f = app.menuFigures else { return }
        if !force && f.sameFigures(savedMenuSummary) { return }
        let s = MenuSummary(savedAt: services.now().timeIntervalSince1970, canGo: f.canGo, ownFilesOffer: f.ownFilesOffer,
                            scannedAt: f.scannedAt)
        guard RealHomeGuard.allows(path) else { return }
        do { try s.write(path); savedMenuSummary = s } catch { log.error("menu summary not saved: \(error.localizedDescription, privacy: .public)") }
    }

    func removeMenuSummary() {
        guard let path = services.menuSummaryPath, RealHomeGuard.allows(path) else { return }
        unlink(path)
        savedMenuSummary = nil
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
