// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Settings, a place in the sidebar (docs/SPEC.md section 9; docs/DESIGN.md section 10). It uses the stage's header
// and scrolls inside the stage. Each section is a heading with its glyph hanging in the gutter, over one tonal plate
// that holds its rows. Every switch is a whole row (a `TickRow` with a switch at its end). Each choice applies at
// once and is kept on this Mac; each section that holds a choice has "Reset to defaults".

import AppKit
import OortCleanCore
import SwiftUI

/// The sections of Settings, top to bottom: the few things most people want first.
public enum SettingsSection: String, CaseIterable, Sendable {
    case cleaning, never, access, files, scanning, appearance, menuBar, agents, oort, about

    var title: String {
        switch self {
        case .cleaning: "Cleaning"
        case .never: "Never touch"
        case .access: "Access"
        case .files: "Files"
        case .scanning: "Scanning"
        case .appearance: "Appearance"
        case .menuBar: "Menu bar"
        case .agents: "Agents"
        case .oort: "oort"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .cleaning: "sparkles"
        case .never: "hand.raised"
        case .access: "lock.open"
        case .files: "doc.on.doc"
        case .scanning: "arrow.clockwise"
        case .appearance: "circle.lefthalf.filled"
        case .menuBar: "menubar.rectangle"
        case .agents: "terminal"
        case .oort: "icloud"
        case .about: "info.circle"
        }
    }
}

extension EnvironmentValues {
    /// Off screen only: the section the page is drawn scrolled to. The renders use it; the app scrolls itself.
    @Entry public var settingsScrolledTo: SettingsSection? = nil
    /// Off screen only: Cleaning's list of Junk's rules drawn open.
    @Entry public var settingsRulesOpen: Bool = false
}

public struct SettingsPlace: View {
    var app: AppModel
    @Environment(\.live) private var live
    @Environment(\.settingsScrolledTo) private var scrolledTo

    public init(app: AppModel) { self.app = app }

    public var body: some View {
        Stage(title: "Settings", figure: nil, sentence: "Each choice applies at once and is kept on this Mac.") {
            StageScroll(content: column)
        } quiet: {
            EmptyView()
        } filled: {
            EmptyView()
        }
        .foregroundStyle(Palette.text)
        .task {
            await app.settings.readHeld()
            app.settings.readCounts()
            app.settings.readMenuAgent()
        }
    }

    /// The sections, in a column no wider than a page's measure. Off screen, from the section it is scrolled to.
    private var column: some View {
        let shown = SettingsSection.allCases.drop { s in !live && scrolledTo != nil && s != scrolledTo }
        return VStack(alignment: .leading, spacing: Space.xl) {
            ForEach(Array(shown), id: \.self) { s in section(s).id(s) }
        }
        // Every row at its full height: the list scrolls, it never squeezes a row.
        .fixedSize(horizontal: false, vertical: true)
        // The glyphs hang to the left of the plates, inside the stage's side margin.
        .padding(.leading, SettingsMetrics.gutter)
        .padding(.bottom, Space.l)
        .frame(maxWidth: Size.column, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func section(_ s: SettingsSection) -> some View {
        let m = app.settings!
        switch s {
        case .cleaning: CleaningSection(app: app, model: m)
        case .never: NeverTouchSection(model: m.lists)
        case .access: AccessSection(access: app.access)
        case .files: FilesSection(model: m)
        case .scanning: ScanningSection(model: m)
        case .appearance: AppearanceSection(model: m)
        case .menuBar: MenuBarSection(model: m)
        case .agents: AgentsSection(model: m)
        case .oort: OortSection(app: app, model: m)
        case .about: AboutSection(model: m, open: { app.files.services.openURL($0) })
        }
    }
}

enum SettingsMetrics {
    /// How far a section's glyph hangs left of its plate's edge: it ends 8 pt before the heading, which stands on the
    /// plate's text edge, and it lines up with the stage's title.
    static let gutter: CGFloat = Size.icon + Space.xs - Space.m
    /// The least width a row's words keep beside its controls before the controls go under them.
    static let wordsLeast: CGFloat = 260 // off-scale: about 40 characters of body text
}

/// One section: its glyph in the gutter, its heading on the plate's text edge, "Reset to defaults" at the heading's
/// end when the section holds a choice, and the plate.
struct SettingsGroup<Content: View>: View {
    var section: SettingsSection
    /// Nil: the section holds no choice to reset. False: every choice is at its default, so the button is off.
    var reset: (changed: Bool, action: () -> Void)? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text(section.title).font(TypeStyle.heading).foregroundStyle(Palette.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Space.m)
                if let reset {
                    QuietButton(title: "Reset to defaults", enabled: reset.changed, action: reset.action)
                        .accessibilityLabel("Reset \(section.title) to defaults")
                }
            }
            .frame(minHeight: Size.control)
            .padding(.leading, Space.m)
            .overlay(alignment: .leading) {
                Image(systemName: section.symbol)
                    .font(.system(size: TypeStyle.headingSize, weight: .medium))
                    .foregroundStyle(Palette.secondaryText)
                    .frame(width: Size.icon, height: Size.icon)
                    .offset(x: -SettingsMetrics.gutter)
                    .accessibilityHidden(true)
            }
            // One row rhythm: rows sit 4 pt apart, each at least a row high, as the tick rows do.
            Box { VStack(alignment: .leading, spacing: Space.xxs) { content } }
        }
    }
}

/// A line of help under a row, or a plain fact in the plate.
struct SettingsLine: View {
    var text: String
    var body: some View {
        Text(text).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A switch row: the whole row is the target, its name and one short line of help where the effect is not obvious.
struct SettingsSwitch: View {
    var id: String
    var title: String
    var help: String? = nil
    var on: Bool
    var refusal: String? = nil
    var set: (Bool) -> Void

    var body: some View {
        TickRow(id: "settings-\(id)", state: on ? .on : .off, refusal: refusal,
                label: help.map { "\(title), \($0)" } ?? title, alignment: .center, switchStyle: true, toggle: { set(!on) }) {
            VStack(alignment: .leading, spacing: 2) { // off-scale: a name and its help line read as one
                Text(title).font(TypeStyle.medium).foregroundStyle(Palette.text)
                if let help {
                    Text(help).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// A row with a fact on the left and controls on the right, one row high. In a narrow plate the controls go under
/// the words, so neither is squeezed.
struct SettingsFactRow<Trailing: View>: View {
    var title: String
    var value: String? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.s) {
                words.frame(minWidth: SettingsMetrics.wordsLeast, idealWidth: SettingsMetrics.wordsLeast, maxWidth: .infinity, alignment: .leading)
                trailing.fixedSize()
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                words.frame(maxWidth: .infinity, alignment: .leading)
                trailing.fixedSize()
            }
        }
        .padding(.vertical, Space.xxs)
        .frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) { // off-scale: a name and its value read as one
            Text(title).font(TypeStyle.medium).foregroundStyle(Palette.text)
            if let value {
                Text(value).font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: Cleaning

struct CleaningSection: View {
    var app: AppModel
    var model: SettingsModel
    @State private var rulesOpen = false
    @Environment(\.settingsRulesOpen) private var rulesOpenStill
    @Environment(\.live) private var live

    static let keepTitle = "Keep removed things for 7 days"
    static let keepLine = "They can be put back. The space is freed after 7 days, or when you say."

    var body: some View {
        SettingsGroup(section: .cleaning, reset: (model.cleaningChanged, model.resetCleaning)) {
            // Off by default (the owner, 2026-12-05): a clean frees the space at once. On: removed things are held.
            SettingsSwitch(id: "keep", title: Self.keepTitle, help: Self.keepLine, on: app.keepsRemoved) { app.keepsRemoved = $0 }
            if model.heldBytes > 0 {
                SettingsFactRow(title: "Held now",
                                value: "\(Format.bytes(model.heldBytes)) from \(Format.count(model.held.count, "clean", "cleans")), freed when their 7 days are over.") {
                    QuietButton(title: "Free now") { Task { await model.freeAllHeld() } }
                }
            }
            SettingsSwitch(id: "ask", title: "Ask before every clean",
                           help: "Clean shows the exact list first, in Junk and the Overview.",
                           on: model.askBeforeClean, set: model.setAskBeforeClean)
            PlateButton(action: { withAnimation(Motion.curve(Motion.glide)) { rulesOpen.toggle() } }) {
                HStack(spacing: Space.s) {
                    VStack(alignment: .leading, spacing: 2) { // off-scale: a name and its help line read as one
                        Text("What Junk ticks by default").font(TypeStyle.medium).foregroundStyle(Palette.text)
                        Text(model.junkTicks.isEmpty ? "As the rules say: only what rebuilds by itself."
                             : "\(Format.count(model.junkTicks.count, "rule", "rules")) changed from the rules' own choice.")
                            .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    }
                    Spacer(minLength: Space.m)
                    Image(systemName: "chevron.right").font(.system(size: TypeStyle.bodySize, weight: .semibold))
                        .foregroundStyle(Palette.secondaryText)
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .frame(minHeight: Size.row)
                .padding(.vertical, Space.xxs)
            }
            .accessibilityLabel("What Junk ticks by default")
            .accessibilityValue(open ? "open" : "closed")
            if open { rules }
        }
    }

    private var open: Bool { live ? rulesOpen : rulesOpenStill }

    @ViewBuilder private var rules: some View {
        ForEach(model.junkRules, id: \.group) { g in
            Text(g.group).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                .frame(height: Size.textRow, alignment: .bottom)
                .accessibilityAddTraits(.isHeader)
            ForEach(g.rules) { r in
                let fixed = JunkTickDefaults.fixedReason(ruleId: r.id)
                TickRow(id: "settings-rule-\(r.id)", state: model.ticksByDefault(r) ? .on : .off, refusal: fixed,
                        label: "\(r.title), ticked by default", alignment: .top,
                        toggle: { model.setTicksByDefault(r, !model.ticksByDefault(r)) }) {
                    VStack(alignment: .leading, spacing: 2) { // off-scale: a name and its line read as one
                        Text(r.title).font(TypeStyle.body).foregroundStyle(Palette.text)
                        Text(fixed ?? Self.line(r)).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// What a person needs to decide: what the rules chose, and whether it comes back by itself.
    static func line(_ r: SettingsModel.RuleChoice) -> String {
        "\(r.ruleDefault ? "The rules tick it." : "The rules leave it unticked.") \(r.why)"
    }
}

// MARK: Never touch

/// What oort clean must never touch, and folders it must not read (SPEC section 3, rule 11). Added through the open
/// panel, by dropping files and folders on the list, or from a row's "Never Touch This"; removed with a button.
struct NeverTouchSection: View {
    var model: PersonalListsModel

    var body: some View {
        SettingsGroup(section: .never) {
            if let p = model.problem {
                SettingsLine(text: p).padding(.vertical, Space.xs)
            }
            list(title: "Keep", line: "Never offered and never removed, nor anything inside. Add, or drop files and folders here.",
                 paths: model.lists.keep, onlyFolders: false, remove: model.removeKeep, add: {
                if let p = Self.choose(folders: true, files: true, prompt: "Keep") { model.addKeep(p) }
            }, dropped: model.addKeep)
            list(title: "Don't look inside", line: "Never read. Their size shows as not looked at. Add, or drop folders here.",
                 paths: model.lists.skip, onlyFolders: true, remove: model.removeSkip, add: {
                if let p = Self.choose(folders: true, files: false, prompt: "Don't look inside") { model.addSkip(p) }
            }, dropped: model.addSkip)
        }
    }

    private func list(title: String, line: String, paths: [String], onlyFolders: Bool, remove: @escaping (String) -> Void,
                      add: @escaping () -> Void, dropped: @escaping (String) -> Void) -> some View {
        DropList(onlyFolders: onlyFolders, enabled: model.problem == nil, dropped: dropped) {
            SettingsFactRow(title: title, value: line) {
                QuietButton(title: "Add", enabled: model.problem == nil, action: add)
                    .accessibilityLabel("Add to \(title)")
            }
            ForEach(paths, id: \.self) { p in
                HStack(spacing: Space.s) {
                    Image(systemName: "folder").font(.system(size: TypeStyle.bodySize)).foregroundStyle(Palette.secondaryText)
                        .frame(width: Size.icon)
                        .accessibilityHidden(true)
                    Text(model.display(p)).font(TypeStyle.body).lineLimit(1).truncationMode(.head)
                        .help(model.display(p))
                    Spacer(minLength: Space.m)
                    QuietButton(title: "Remove", enabled: model.problem == nil) { remove(p) }
                        .accessibilityLabel("Remove \(model.display(p))")
                }
                .frame(height: Size.row)
            }
        }
    }

    /// The system's open panel. The person's choice is the only way an entry is added.
    @MainActor static func choose(folders: Bool, files: Bool, prompt: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = folders
        panel.canChooseFiles = files
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}

/// A list that takes files or folders dropped on it from the Finder: its outline shows while something is over it.
/// A drop is the person's choice, as the open panel is.
struct DropList<Content: View>: View {
    var onlyFolders: Bool
    var enabled: Bool
    var dropped: (String) -> Void
    @ViewBuilder var content: Content
    @State private var over = false
    @Environment(\.live) private var live

    var body: some View {
        // Off screen there is nothing to drop, and the renderer cannot draw a drop target.
        if live { list.onDrop(of: [.fileURL], isTargeted: $over, perform: take) } else { list }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: Space.xxs) { content }
            .background {
                RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                    .strokeBorder(Palette.press, lineWidth: 2)
                    .padding(.horizontal, -Space.xs)
                    .opacity(over && enabled ? 1 : 0)
                    .animation(Motion.curve(Motion.hover), value: over)
            }
    }

    /// A drop is the person's choice, as the open panel is. Only file URLs; the skip list takes folders only.
    private func take(_ providers: [NSItemProvider]) -> Bool {
        guard enabled else { return false }
        for p in providers {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL else { return }
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                guard !onlyFolders || isDir else { return }
                let path = url.path
                Task { @MainActor in dropped(path) }
            }
        }
        return true
    }
}

// MARK: Access

/// What the app may see now (SPEC section 8), read afresh at every launch, with the buttons that exist: change the
/// choice, open System Settings, allow a refused folder there.
struct AccessSection: View {
    var access: AccessModel

    var body: some View {
        SettingsGroup(section: .access) {
            SettingsFactRow(title: "Full Disk Access", value: access.fullAccess ? "On. You can turn it off in System Settings."
                            : "Off. Part of the disk is not looked at.") {
                if access.fullAccess {
                    QuietButton(title: "Open System Settings") { access.openFullAccessSettings() }
                } else {
                    QuietButton(title: "Change") { access.reopen() }
                }
            }
            ForEach(AccessModel.folders, id: \.self) { name in
                SettingsFactRow(title: name, value: folderState(name)) {
                    if !access.fullAccess, access.record.answers[name] == .refused {
                        QuietButton(title: "Allow in System Settings") { access.allowLater(name) }
                    }
                }
            }
        }
    }

    private func folderState(_ name: String) -> String {
        if access.fullAccess { return "Allowed." }
        switch access.record.answers[name] {
        case .allowed: return "Allowed."
        case .refused: return "Not allowed. Not looked at."
        case nil: return access.record.choice == .folders ? "Not asked yet." : "Not looked at."
        }
    }
}

// MARK: Files

struct FilesSection: View {
    var model: SettingsModel

    var body: some View {
        SettingsGroup(section: .files, reset: (model.filesChanged, model.resetFiles)) {
            SettingsFactRow(title: "Large means", value: "The largest list shows files of this size and more.") {
                Segments(options: Prefs.largeChoices.map { ($0, Self.mb($0)) }, selected: model.largeMinMB, choose: model.setLargeMinMB)
            }
            SettingsFactRow(title: "Old means", value: "Not changed, and not opened as far as Spotlight knows, for this long.") {
                Segments(options: FilesModel.OldAfter.allCases.map { ($0.rawValue, $0.title) }, selected: model.oldAfterDays,
                         choose: model.setOldAfterDays)
            }
            SettingsFactRow(title: "Duplicates from", value: "Smaller copies are not compared.") {
                Segments(options: Prefs.duplicatesChoices.map { ($0, Self.mb($0)) }, selected: model.duplicatesMinMB,
                         choose: model.setDuplicatesMinMB)
            }
            SettingsSwitch(id: "hidden", title: "List hidden files",
                           help: "Files whose name, or a folder's, starts with a dot. The Map shows their space either way.",
                           on: model.listsHidden, set: model.setListsHidden)
        }
    }

    static func mb(_ n: Int) -> String { n >= 1000 ? "\(n / 1000) GB" : "\(n) MB" }
}

// MARK: Scanning

struct ScanningSection: View {
    var model: SettingsModel

    var body: some View {
        SettingsGroup(section: .scanning, reset: (model.scanningChanged, model.resetScanning)) {
            SettingsSwitch(id: "scan-open", title: "Scan when the app opens",
                           help: "Off: the Map from the last scan shows until you press Scan again.",
                           on: model.scanAtOpen, set: model.setScanAtOpen)
            SettingsSwitch(id: "saved-map", title: "Keep the Map for an instant launch",
                           help: "Off: nothing is saved, and the saved Map is deleted.",
                           on: model.keepSavedMap, set: model.setKeepSavedMap)
            SettingsFactRow(title: "What was scanned", value: model.scanNote ?? "Kept only on this Mac, in oort clean's own folder.") {
                HStack(spacing: Space.xs) {
                    QuietButton(title: "Scan again", enabled: model.canScanAgain) { Task { await model.scanAgain() } }
                    QuietButton(title: "Forget", action: model.forgetScans)
                        .help("Forget what was scanned")
                        .accessibilityLabel("Forget what was scanned")
                }
            }
        }
    }
}

// MARK: Appearance

struct AppearanceSection: View {
    var model: SettingsModel

    var body: some View {
        SettingsGroup(section: .appearance, reset: (model.appearanceChanged, model.resetAppearance)) {
            SettingsFactRow(title: "Look", value: "For oort clean only.") {
                Segments(options: [(0, "System"), (1, "Light"), (2, "Dark")], selected: model.appearance, choose: model.setAppearance)
            }
            SettingsLine(text: "Motion follows Reduce Motion in System Settings, Accessibility, Display. oort clean has no switch of its own for it.")
                .padding(.vertical, Space.xs)
        }
    }
}

// MARK: Menu bar

/// Off by default (SPEC section 3, rule 9): nothing starts at login, nothing shows in the menu bar and nothing asks
/// for notifications until the person turns a switch on here (docs/MENU-BAR.md).
struct MenuBarSection: View {
    var model: SettingsModel

    var body: some View {
        SettingsGroup(section: .menuBar, reset: (model.menuBarChanged, model.resetMenuBar)) {
            SettingsSwitch(id: "menu-bar", title: "Show in the menu bar",
                           help: "Free space, memory, CPU, battery and network, one click away. A small part of oort clean starts when you log in. It only reads; cleaning stays here.",
                           on: model.menuBar, set: model.setMenuBar)
            SettingsSwitch(id: "menu-bar-free", title: "Show the free space beside the icon",
                           help: "Checked once a minute.", on: model.menuBarFreeSpace,
                           refusal: model.menuBar ? nil : "Turn on Show in the menu bar first.", set: model.setMenuBarFreeSpace)
            SettingsSwitch(id: "low-disk", title: "Remind me when the disk is nearly full",
                           help: "One notification when free space falls below this, and none again until it is back. It opens Junk; nothing is cleaned until you press Clean. macOS asks once whether oort clean Menu may notify you.",
                           on: model.lowDiskReminder, set: model.setLowDiskReminder)
            SettingsFactRow(title: "Nearly full means", value: "Less free space than this.") {
                Segments(options: Prefs.lowDiskChoices.map { ($0, "\($0) GB") }, selected: model.lowDiskGB, choose: model.setLowDiskGB)
            }
            if let p = model.menuBarProblem {
                SettingsFactRow(title: "Menu bar", value: p.text) {
                    if let fix = p.fix {
                        QuietButton(title: fix, action: model.fixMenuAgent)
                    }
                }
            }
        }
    }
}

// MARK: Agents

struct AgentsSection: View {
    var model: SettingsModel

    var body: some View {
        SettingsGroup(section: .agents, reset: (model.agentsChanged, model.resetAgents)) {
            SettingsSwitch(id: "agents", title: "Answer agents on this Mac",
                           help: "oortclean mcp lets an AI agent read where your disk went. It only reads; only you clean, here. Off: it tells every agent you turned it off.",
                           on: model.agentsAnswer, set: model.setAgentsAnswer)
            line("Claude Code", SettingsModel.claudeLine)
            line("Codex", SettingsModel.codexLine)
            SettingsLine(text: "Each line expects the command-line tool at ~/.local/bin/oortclean, built from the source (docs/AGENTS-USE.md). The agent skills are in the source too, in skills/.")
                .padding(.vertical, Space.xs)
        }
    }

    private func line(_ who: String, _ text: String) -> some View {
        HStack(spacing: Space.s) {
            VStack(alignment: .leading, spacing: 2) { // off-scale: a name and its line read as one
                Text(who).font(TypeStyle.medium)
                Text(text).font(.system(size: TypeStyle.bodySize - 1, design: .monospaced)).foregroundStyle(Palette.secondaryText)
                    .lineLimit(1).truncationMode(.middle)
                    .help(text)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            QuietButton(title: "Copy") { model.copy(text) }
                .accessibilityLabel("Copy the line for \(who)")
        }
        .frame(minHeight: Size.row)
        .padding(.vertical, Space.xxs)
    }
}

// MARK: oort

struct OortSection: View {
    var app: AppModel
    var model: SettingsModel

    var body: some View {
        SettingsGroup(section: .oort, reset: (model.oortChanged, model.resetOort)) {
            SettingsSwitch(id: "offer", title: "Show the offer of oort next to your own files",
                           help: "In Files, and in one line of the Overview when your own files take the most room. Never in Junk or Apps.",
                           on: app.files.offerEnabled, set: model.setOffer)
            SettingsFactRow(title: "What this app counted",
                            value: "\(model.countsLine) Counted on this Mac with no identifier, and sent nowhere. A purchase cannot be seen from here.") {
                QuietButton(title: "Set to zero", enabled: model.counts.values.reduce(0, +) > 0, action: model.resetCounts)
                    .accessibilityLabel("Set the counts to zero")
            }
        }
    }
}

// MARK: About

struct AboutSection: View {
    var model: SettingsModel
    var open: (URL) -> Void

    var body: some View {
        SettingsGroup(section: .about) {
            SettingsFactRow(title: "Version", value: SettingsModel.version() ?? "Not a built copy of the app.") { EmptyView() }
            SettingsFactRow(title: "Licence", value: "GNU GPL, version 3 or later. The Funnel Display font is under the SIL Open Font License 1.1.") { EmptyView() }
            SettingsFactRow(title: "Source", value: "Free software: read it, build it, change it.") {
                QuietButton(title: "Open the source") { open(SettingsModel.sourceURL) }
            }
            SettingsFactRow(title: "Signature", value: model.signature ?? "Who signed this copy, read on this Mac.") {
                QuietButton(title: "Check", action: model.checkSignature)
                    .accessibilityLabel("Check the signature of this copy")
            }
            SettingsFactRow(title: "Updates", value: "oort clean does not update itself. A new version is a new download.") { EmptyView() }
        }
    }
}
