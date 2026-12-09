// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Settings, a place in the sidebar (docs/SPEC.md section 9; docs/DESIGN.md section 10). It uses the stage's header
// and scrolls inside the stage. Each section is its glyph and heading on the plate's left edge, over one tonal plate
// that holds its rows. Every setting is one row with its control at the end; a short clause under it only where it
// carries a promise or a caution. Every switch is a whole row (a `TickRow` with a switch at its end). Each choice
// applies at once and is kept on this Mac; each section that holds a choice has "Reset to defaults".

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

    var symbol: OortIcon {
        switch self {
        case .cleaning: .clean
        case .never: .privacy
        case .access: .key
        case .files: .file
        case .scanning: .reload
        case .appearance: .half
        case .menuBar: .menuBar
        case .agents: .terminal
        case .oort: .cloud
        case .about: .info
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
        // No sentence under the title: each switch shows its own state, and the page needs no instructions.
        Stage(title: "Settings", figure: nil, sentence: nil) {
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

    /// The sections, in a column no wider than a page's measure, from the stage's left edge: the title, each
    /// section's glyph and each plate share that edge. Off screen, from the section it is scrolled to.
    private var column: some View {
        let shown = SettingsSection.allCases.drop { s in !live && scrolledTo != nil && s != scrolledTo }
        return VStack(alignment: .leading, spacing: Space.xl) {
            ForEach(Array(shown), id: \.self) { s in section(s).id(s) }
        }
        // Every row at its full height: the list scrolls, it never squeezes a row.
        .fixedSize(horizontal: false, vertical: true)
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
        case .about: AboutSection(model: m, updates: m.updates ?? Updates.shared, open: { app.files.services.openURL($0) })
        }
    }
}

enum SettingsMetrics {
    /// The least width a row's words keep beside its controls before the controls go under them.
    static let wordsLeast: CGFloat = 200 // off-scale: about 30 characters of body text
}

/// One section: its glyph and heading on the plate's own left edge, "Reset to defaults" at the heading's end when
/// the section holds a choice, and the plate.
struct SettingsGroup<Content: View>: View {
    var section: SettingsSection
    /// Nil: the section holds no choice to reset. False: every choice is at its default, so the button is off.
    var reset: (changed: Bool, action: () -> Void)? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            TextLine(face: .heading, spacing: Space.xs) {
                // The glyph's ink starts on the plate's edge, in a column of one width, so every heading starts there too.
                MarkGlyph(icon: section.symbol, face: .heading, tone: Palette.secondaryText)
                    .markBeside(.heading, column: Size.icon, columnAlignment: .leading)
                    .accessibilityHidden(true)
                Text(section.title).foregroundStyle(Palette.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Space.m)
                if let reset {
                    QuietButton(title: "Reset to defaults", enabled: reset.changed, action: reset.action)
                        .accessibilityLabel("Reset \(section.title) to defaults")
                }
            }
            .frame(minHeight: Size.control)
            // One row rhythm: rows sit 4 pt apart, each at least a row high, as the tick rows do.
            Box { VStack(alignment: .leading, spacing: Space.xxs) { content } }
        }
    }
}

/// A plain fact or a problem in the plate, in one short line.
struct SettingsLine: View {
    var text: String
    var tone: Tone = Palette.secondaryText
    var body: some View {
        Text(text).font(TypeStyle.body).foregroundStyle(tone)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A switch row: the whole row is the target, its name, and one short clause under it only where the switch's
/// effect carries a promise or a caution the name cannot.
struct SettingsSwitch: View {
    var id: String
    var title: String
    var help: String? = nil
    var on: Bool
    var refusal: String? = nil
    var set: (Bool) -> Void

    var body: some View {
        TickRow(id: "settings-\(id)", state: on ? .on : .off, refusal: refusal,
                label: help.map { "\(title), \($0)" } ?? title, switchStyle: true, toggle: { set(!on) }) {
            VStack(alignment: .leading, spacing: 2) { // off-scale: a name and its clause read as one
                Text(title).font(TypeStyle.medium).foregroundStyle(Palette.text)
                if let help {
                    Text(help).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(minHeight: Size.control, alignment: .leading)
        }
    }
}

/// A row with a name on the left and its controls or value on the right, one row high. In a narrow plate the
/// controls go under the words, so neither is squeezed.
struct SettingsFactRow<Trailing: View>: View {
    var title: String
    var value: String? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.s) {
                // A name alone keeps its own width; a name with a value keeps room for the value to read.
                if value == nil {
                    words.fixedSize().frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    words.frame(minWidth: SettingsMetrics.wordsLeast, idealWidth: SettingsMetrics.wordsLeast, maxWidth: .infinity, alignment: .leading)
                }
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

/// A value at a row's end, in the secondary colour: what a choice is now, where the row has no control of its own.
struct SettingsValue: View {
    var text: String
    var body: some View {
        Text(text).font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText).lineLimit(1)
    }
}

/// A state at a row's end: a check in the safe colour when it is allowed or on, else the state in words.
struct SettingsState: View {
    var ok: Bool
    var words: String
    var body: some View {
        Group {
            if ok {
                MarkGlyph(icon: .done, face: .body, tone: Palette.safe).markBeside(.body).help(words)
            } else {
                Text(words).font(TypeStyle.body).foregroundStyle(Palette.secondaryText).lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words)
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
    static let keepLine = "They can be put back until then."

    var body: some View {
        SettingsGroup(section: .cleaning, reset: (model.cleaningChanged, model.resetCleaning)) {
            // Off by default (the owner, 2026-12-05): a clean frees the space at once. On: removed things are held.
            SettingsSwitch(id: "keep", title: Self.keepTitle, help: Self.keepLine, on: app.keepsRemoved) { app.keepsRemoved = $0 }
            if model.heldBytes > 0 {
                ItemRow(title: "Held now", detail: "from \(Format.count(model.heldCleans, "clean", "cleans"))") {
                    RowMark(glyph: .clock)
                } trailing: {
                    HStack(spacing: Space.xs) {
                        Text(Format.bytes(model.heldBytes)).font(TypeStyle.amount)
                        QuietButton(title: "Free now") { Task { await model.freeAllHeld() } }
                    }
                    .fixedSize()
                }
                .frame(minHeight: Size.row)
            }
            if model.notDeletedBytes > 0 {
                // Never added to "Held now": it cannot be put back (SPEC section 3 rule 8).
                let n = model.notDeletedCount
                ItemRow(title: "Could not finish deleting",
                        detail: "\(Format.count(n, "item", "items")). \(n == 1 ? "It" : "They") cannot be put back.", detailIsSentence: true) {
                    RowMark(glyph: .attention, tone: Palette.problem)
                } trailing: {
                    HStack(spacing: Space.xs) {
                        Text(Format.bytes(model.notDeletedBytes)).font(TypeStyle.amount)
                        QuietButton(title: "Free now") { Task { await model.freeNotDeleted() } }
                    }
                    .fixedSize()
                }
                .frame(minHeight: Size.row)
            }
            SettingsSwitch(id: "ask", title: "Ask before every clean", help: "Junk and the Overview show the exact list first.",
                           on: model.askBeforeClean, set: model.setAskBeforeClean)
            PlateButton(action: { withAnimation(Motion.curve(Motion.glide)) { rulesOpen.toggle() } }) {
                TextLine(face: .medium, spacing: Space.s) {
                    Text("What Junk ticks by default").foregroundStyle(Palette.text)
                    Spacer(minLength: Space.m)
                    SettingsValue(text: ticksValue)
                    MarkGlyph(icon: .chevron, face: .body, tone: Palette.secondaryText)
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .markBeside(.body)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: Size.row)
            }
            .accessibilityLabel("What Junk ticks by default")
            .accessibilityValue("\(ticksValue), \(open ? "open" : "closed")")
            if open { rules }
        }
    }

    private var open: Bool { live ? rulesOpen : rulesOpenStill }

    /// The choice as it stands: the rules' own, or how many rules the person changed.
    private var ticksValue: String {
        model.junkTicks.isEmpty ? "Only what rebuilds by itself" : "\(Format.count(model.junkTicks.count, "rule", "rules")) changed"
    }

    @ViewBuilder private var rules: some View {
        ForEach(model.junkRules, id: \.group) { g in
            Text(g.group).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                .frame(height: Size.textRow, alignment: .bottom)
                .accessibilityAddTraits(.isHeader)
            ForEach(g.rules) { r in
                let fixed = r.fixedReason
                let ticks = model.ticksByDefault(r)
                let changed = fixed == nil && ticks != r.ruleDefault
                TickRow(id: "settings-rule-\(r.id)", state: ticks ? .on : .off, refusal: fixed,
                        label: "\(r.title), ticked by default\(changed ? ", changed from the rules' choice" : "")",
                        toggle: { model.setTicksByDefault(r, !ticks) }) {
                    TextLine(face: .body, spacing: Space.s) {
                        VStack(alignment: .leading, spacing: 2) { // off-scale: a name and its line read as one
                            Text(r.title).font(TypeStyle.body).foregroundStyle(Palette.text)
                            Text(fixed ?? r.why).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // Always laid out, so nothing moves when a tick changes it.
                        Text("Changed").font(TypeStyle.body).foregroundStyle(Palette.press)
                            .opacity(changed ? 1 : 0)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
    }
}

// MARK: Never touch

/// What oort clean must never touch, and folders it must not read (SPEC section 3, rule 11). Each list: its name and
/// what it promises, its entries as one-line rows, and its own drop target that adds through the open panel. Files and
/// folders dropped anywhere on the list are added too; a row's "Never Touch This" adds from the tabs.
struct NeverTouchSection: View {
    var model: PersonalListsModel

    var body: some View {
        SettingsGroup(section: .never) {
            if let p = model.problem {
                MarkText(face: .body) {
                    MarkGlyph(icon: .attention, face: .body, tone: Palette.problem).accessibilityHidden(true)
                } words: {
                    SettingsLine(text: p, tone: Palette.problem)
                }
                .padding(.vertical, Space.xs)
            }
            VStack(alignment: .leading, spacing: Space.m) {
                list(title: "Keep", line: "Never offered or removed, nor anything inside.", add: "Add a file or folder",
                     paths: model.lists.keep, onlyFolders: false, remove: model.removeKeep, choose: {
                    if let p = Self.choose(folders: true, files: true, prompt: "Keep") { model.addKeep(p) }
                }, dropped: model.addKeep)
                list(title: "Don't look inside", line: "Never read. Their size shows as not looked at.", add: "Add a folder",
                     paths: model.lists.skip, onlyFolders: true, remove: model.removeSkip, choose: {
                    if let p = Self.choose(folders: true, files: false, prompt: "Don't look inside") { model.addSkip(p) }
                }, dropped: model.addSkip)
            }
            .padding(.vertical, Space.xs)
        }
    }

    private func list(title: String, line: String, add: String, paths: [String], onlyFolders: Bool,
                      remove: @escaping (String) -> Void, choose: @escaping () -> Void,
                      dropped: @escaping (String) -> Void) -> some View {
        DropList(onlyFolders: onlyFolders, enabled: model.problem == nil, dropped: dropped) {
            VStack(alignment: .leading, spacing: 2) { // off-scale: a name and its line read as one
                Text(title).font(TypeStyle.medium).foregroundStyle(Palette.text).accessibilityAddTraits(.isHeader)
                Text(line).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, Space.xxs)
            ForEach(paths, id: \.self) { p in
                let shown = model.display(p)
                ItemRow(title: Format.name(p), detail: Format.folder(p, home: model.home)) {
                    RowMark(glyph: Self.isFile(p) ? .file : .folder)
                } trailing: {
                    QuietButton(title: "Remove", enabled: model.problem == nil) { remove(p) }
                        .accessibilityLabel("Remove \(shown)")
                        .fixedSize()
                }
                .frame(minHeight: Size.row)
            }
            DropWell(title: add, enabled: model.problem == nil, action: choose)
                .accessibilityLabel("\(add) to \(title)")
        }
    }

    /// A file on the keep list draws the file mark; a folder, or a path not there now, the folder mark.
    static func isFile(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && !dir.boolValue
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

/// The last row of a list: the place things are dropped on, and the one press that adds through the open panel. A
/// dashed outline, the add mark and the action's name in the press colour; hover lifts it to the hover plate.
struct DropWell: View {
    var title: String
    var enabled: Bool
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        PressButton(action: action) {
            MarkText(face: .medium) {
                MarkGlyph(icon: .folderAdd, face: .medium, tone: nil).accessibilityHidden(true)
            } words: {
                Text(title)
                Spacer(minLength: 0)
            }
            .foregroundStyle(enabled ? Palette.press : Palette.disabledText)
            .padding(.horizontal, Space.s)
            .frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                shape.fill(Palette.hoverPlate).opacity(hover && enabled ? 1 : 0)
                shape.strokeBorder(Palette.secondaryText.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            .animation(Motion.curve(Motion.hover), value: hover)
            .contentShape(Rectangle())
        }
        .focusEffectDisabled()
        .disabled(!enabled)
        .onHover { hover = $0 }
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
                    .padding(-Space.xs)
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

/// What the app may see now (SPEC section 8), read afresh at every launch: Full Disk Access and each folder macOS asks
/// about, each a row with its mark, a check where it is allowed or its state in words, and the one button that
/// changes it.
struct AccessSection: View {
    var access: AccessModel

    var body: some View {
        SettingsGroup(section: .access) {
            ItemRow(title: "Full Disk Access", detail: access.fullAccess ? nil : "Part of the disk is not looked at",
                    detailIsSentence: true) {
                RowMark(glyph: .drive)
            } trailing: {
                HStack(spacing: Space.xs) {
                    SettingsState(ok: access.fullAccess, words: access.fullAccess ? "On" : "Off")
                    if access.fullAccess {
                        QuietButton(title: "Open System Settings") { access.openFullAccessSettings() }
                    } else {
                        QuietButton(title: "Change") { access.reopen() }
                    }
                }
                .fixedSize()
            }
            .frame(minHeight: Size.row)
            ForEach(AccessModel.folders, id: \.self) { name in
                let refused = !access.fullAccess && access.record.answers[name] == .refused
                ItemRow(title: name, detail: nil) {
                    RowMark(glyph: Self.glyph(name))
                } trailing: {
                    HStack(spacing: Space.xs) {
                        SettingsState(ok: allowed(name), words: folderState(name))
                        if refused {
                            QuietButton(title: "Allow in System Settings") { access.allowLater(name) }
                                .accessibilityLabel("Allow \(name) in System Settings")
                        }
                    }
                    .fixedSize()
                }
                .frame(minHeight: Size.row)
            }
        }
    }

    static func glyph(_ name: String) -> OortIcon {
        switch name {
        case "Desktop": .desktop
        case "Documents": .documents
        case "Downloads": .download
        default: .folder
        }
    }

    private func allowed(_ name: String) -> Bool { access.fullAccess || access.record.answers[name] == .allowed }

    private func folderState(_ name: String) -> String {
        if allowed(name) { return "Allowed" }
        switch access.record.answers[name] {
        case .refused: return "Not allowed"
        case .allowed: return "Allowed"
        case nil: return access.record.choice == .folders ? "Not asked yet" : "Not looked at"
        }
    }
}

// MARK: Files

struct FilesSection: View {
    var model: SettingsModel

    var body: some View {
        SettingsGroup(section: .files, reset: (model.filesChanged, model.resetFiles)) {
            SettingsFactRow(title: "Large files from") {
                Segments(options: Prefs.largeChoices.map { ($0, Self.mb($0)) }, selected: model.largeMinMB, choose: model.setLargeMinMB)
            }
            SettingsFactRow(title: "Old means", value: "Not opened or changed, as far as Spotlight knows.") {
                Segments(options: FilesModel.OldAfter.allCases.map { ($0.rawValue, $0.title) }, selected: model.oldAfterDays,
                         choose: model.setOldAfterDays)
            }
            SettingsFactRow(title: "Duplicates from") {
                Segments(options: Prefs.duplicatesChoices.map { ($0, Self.mb($0)) }, selected: model.duplicatesMinMB,
                         choose: model.setDuplicatesMinMB)
            }
            SettingsSwitch(id: "hidden", title: "List hidden files",
                           help: "Names that start with a dot. The Map counts them either way.",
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
            SettingsSwitch(id: "scan-open", title: "Scan when oort clean opens", on: model.scanAtOpen, set: model.setScanAtOpen)
            SettingsSwitch(id: "saved-map", title: "Keep the Map for an instant launch",
                           help: "Off deletes the saved Map.",
                           on: model.keepSavedMap, set: model.setKeepSavedMap)
            SettingsFactRow(title: "What was scanned", value: model.scanNote ?? "Kept only on this Mac.") {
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
            SettingsFactRow(title: "Look", value: "This app only.") {
                Segments(options: [(0, "System"), (1, "Light"), (2, "Dark")], selected: model.appearance, choose: model.setAppearance)
            }
            // No switch of its own: motion follows the system's Reduce Motion.
            SettingsFactRow(title: "Motion") {
                SettingsValue(text: "Follows Reduce Motion in System Settings")
            }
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
                           help: "Starts when you log in. It only reads; cleaning stays here.",
                           on: model.menuBar, set: model.setMenuBar)
            SettingsSwitch(id: "menu-bar-free", title: "Show the free space beside the icon", on: model.menuBarFreeSpace,
                           refusal: model.menuBar ? nil : "Turn on Show in the menu bar first.", set: model.setMenuBarFreeSpace)
            SettingsSwitch(id: "low-disk", title: "Remind me when the disk is nearly full",
                           help: "Nothing is cleaned until you press Clean. macOS asks once to allow notifications.",
                           on: model.lowDiskReminder, set: model.setLowDiskReminder)
            SettingsFactRow(title: "Nearly full below") {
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
                           help: "oortclean mcp lets them read where your disk went. Only you clean.",
                           on: model.agentsAnswer, set: model.setAgentsAnswer)
            line("Claude Code", SettingsModel.claudeLine)
            line("Codex", SettingsModel.codexLine)
            SettingsLine(text: "Both need the oortclean command-line tool in ~/.local/bin, built from oort clean's source code.")
                .padding(.vertical, Space.xs)
        }
    }

    private func line(_ who: String, _ text: String) -> some View {
        HStack(spacing: Space.xs) {
            RowMark(glyph: .terminal)
            VStack(alignment: .leading, spacing: 2) { // off-scale: a name and its line read as one
                Text(who).font(TypeStyle.medium)
                // The whole command, wrapped where it is long: a line cut in its middle cannot be read or checked.
                Text(text).font(.system(size: TypeStyle.bodySize - 1, design: .monospaced)).foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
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
                           help: "On the Overview. Never in Junk or Apps.",
                           on: app.files.offerEnabled, set: model.setOffer)
            SettingsFactRow(title: "What this app counted",
                            value: "\(model.countsLine) No identifier, sent nowhere. A purchase cannot be seen.") {
                QuietButton(title: "Set to zero", enabled: model.counts.values.reduce(0, +) > 0, action: model.resetCounts)
                    .accessibilityLabel("Set the counts to zero")
            }
        }
    }
}

// MARK: About

struct AboutSection: View {
    var model: SettingsModel
    /// The released app's updater; nil in the Dev build, the tests and the renders.
    var updates: Updates? = Updates.shared
    var open: (URL) -> Void

    var body: some View {
        SettingsGroup(section: .about, reset: updates.map { u in (changed: !u.automatic, action: { u.setAutomatic(true) }) }) {
            SettingsFactRow(title: "Version") { SettingsValue(text: SettingsModel.version() ?? "Not a built copy") }
            if let u = updates {
                SettingsSwitch(id: "updates", title: "Check for updates automatically", help: Updates.promise,
                               on: u.automatic, set: u.setAutomatic)
                SettingsFactRow(title: "Updates", value: u.checkedLine) {
                    QuietButton(title: "Check now", enabled: u.canCheck, action: u.check)
                        .accessibilityLabel("Check for updates now")
                }
                SettingsFactRow(title: "Updater") { SettingsValue(text: "Sparkle, MIT License") }
            } else {
                SettingsFactRow(title: "Updates") { SettingsValue(text: "This copy does not update itself") }
            }
            SettingsFactRow(title: "Licence") { SettingsValue(text: "GNU GPL 3 or later") }
            SettingsFactRow(title: "Font") { SettingsValue(text: "Funnel Display, SIL Open Font License 1.1") }
            SettingsFactRow(title: "Source") {
                QuietButton(title: "Open the source") { open(SettingsModel.sourceURL) }
            }
            SettingsFactRow(title: "Signature", value: model.signature ?? "Read on this Mac.") {
                QuietButton(title: "Check", action: model.checkSignature)
                    .accessibilityLabel("Check the signature of this copy")
            }
        }
    }
}
