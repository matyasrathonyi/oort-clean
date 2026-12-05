// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Settings, a place in the sidebar (docs/SPEC.md, "Settings"; docs/DESIGN.md section 10). It uses the stage's header
// and scrolls inside the stage. Each section is a heading with its glyph hanging in the gutter, over one tonal plate
// that holds its rows. Every switch is a whole row (a `TickRow` with a switch at its end). Each choice applies at
// once and is kept on this Mac; each section has "Reset to defaults" where it holds a choice.

import AppKit
import OortCleanCore
import SwiftUI

/// The sections of Settings, top to bottom: the few things most people want first.
public enum SettingsSection: String, CaseIterable, Sendable {
    case cleaning, never, access, oort

    var title: String {
        switch self {
        case .cleaning: "Cleaning"
        case .never: "Never touch"
        case .access: "Access"
        case .oort: "oort"
        }
    }

    var symbol: String {
        switch self {
        case .cleaning: "sparkles"
        case .never: "hand.raised"
        case .access: "lock.open"
        case .oort: "icloud"
        }
    }
}

extension EnvironmentValues {
    /// Off screen only: the section the page is drawn scrolled to. The renders use it; the app scrolls itself.
    @Entry public var settingsScrolledTo: SettingsSection? = nil
}

public struct SettingsPlace: View {
    var app: AppModel
    @State private var lists: PersonalListsModel
    @Environment(\.live) private var live
    @Environment(\.settingsScrolledTo) private var scrolledTo

    public init(app: AppModel) {
        self.app = app
        let lists = PersonalListsModel(store: app.files.services.personalLists, home: app.files.services.home)
        // A change reaches the Overview, Junk and Files at once, without a relaunch.
        lists.onChange = { [weak app] skipChanged in Task { await app?.personalListsChanged(skipChanged: skipChanged) } }
        _lists = State(initialValue: lists)
    }

    public var body: some View {
        Stage(title: "Settings", figure: nil, sentence: "Each choice applies at once and is kept on this Mac.") {
            StageScroll(content: column)
        } quiet: {
            EmptyView()
        } filled: {
            EmptyView()
        }
        .foregroundStyle(Palette.text)
    }

    /// The sections, in a column no wider than a page's measure. Off screen, from the section it is scrolled to.
    private var column: some View {
        let shown = SettingsSection.allCases.drop { s in !live && scrolledTo != nil && s != scrolledTo }
        return VStack(alignment: .leading, spacing: Space.xl) {
            ForEach(Array(shown), id: \.self) { s in section(s).id(s) }
        }
        // The glyphs hang to the left of the plates, inside the stage's side margin.
        .padding(.leading, SettingsMetrics.gutter)
        .padding(.bottom, Space.l)
        .frame(maxWidth: Size.column, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func section(_ s: SettingsSection) -> some View {
        switch s {
        case .cleaning: CleaningSection(app: app)
        case .never: NeverTouchSection(model: lists)
        case .access: AccessSection(access: app.access)
        case .oort: OortSection(app: app)
        }
    }
}

enum SettingsMetrics {
    /// How far a section's glyph hangs left of its plate's edge: it ends 8 pt before the heading, which stands on the
    /// plate's text edge, and it lines up with the stage's title.
    static let gutter: CGFloat = Size.icon + Space.xs - Space.m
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

/// A row with a fact on the left and controls on the right, one row high.
struct SettingsFactRow<Trailing: View>: View {
    var title: String
    var value: String? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Space.s) {
            VStack(alignment: .leading, spacing: 2) { // off-scale: a name and its value read as one
                Text(title).font(TypeStyle.medium).foregroundStyle(Palette.text)
                if let value {
                    Text(value).font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Space.m)
            trailing
        }
        .padding(.vertical, Space.xxs)
        .frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

// MARK: Cleaning

struct CleaningSection: View {
    var app: AppModel

    static let keepTitle = "Keep removed things for 7 days"
    static let keepLine = "They can be put back. The space is freed after 7 days, or when you say."

    var body: some View {
        SettingsGroup(section: .cleaning,
                      reset: (app.keepsRemoved != Prefs.keepRemoved.defaultValue, { app.keepsRemoved = Prefs.keepRemoved.defaultValue })) {
            // Off by default (the owner, 2026-12-05): a clean frees the space at once. On: removed things are held.
            SettingsSwitch(id: "keep", title: Self.keepTitle, help: Self.keepLine, on: app.keepsRemoved) { app.keepsRemoved = $0 }
        }
    }
}

// MARK: Never touch

/// What oort clean must never touch, and folders it must not read (SPEC section 3, rule 11). Added through the open
/// panel, removed with a button.
struct NeverTouchSection: View {
    var model: PersonalListsModel

    var body: some View {
        SettingsGroup(section: .never) {
            if let p = model.problem {
                SettingsLine(text: p).padding(.vertical, Space.xs)
            }
            list(title: "Keep", line: "Never offered and never removed, nor anything inside.",
                 paths: model.lists.keep, remove: model.removeKeep) {
                if let p = Self.choose(folders: true, files: true, prompt: "Keep") { model.addKeep(p) }
            }
            list(title: "Don't look inside", line: "Never read. Their size shows as not looked at.",
                 paths: model.lists.skip, remove: model.removeSkip) {
                if let p = Self.choose(folders: true, files: false, prompt: "Don't look inside") { model.addSkip(p) }
            }
        }
    }

    private func list(title: String, line: String, paths: [String], remove: @escaping (String) -> Void,
                      add: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsFactRow(title: title, value: line) {
                QuietButton(title: "Add", enabled: model.problem == nil, action: add)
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

// MARK: oort

struct OortSection: View {
    var app: AppModel

    private var services: Services { app.files.services }

    var body: some View {
        SettingsGroup(section: .oort,
                      reset: (app.files.offerEnabled != Prefs.showOortOffer.defaultValue, { set(Prefs.showOortOffer.defaultValue) })) {
            SettingsSwitch(id: "offer", title: "Show the offer of oort next to your own files",
                           help: "In Files, and in one line of the Overview when your own files take the most room. Never in Junk or Apps.",
                           on: app.files.offerEnabled, set: set)
            SettingsLine(text: "What this app counts: three events, with no identifier, size, file name or time. The offer of oort was shown (once per launch), it was pressed, and it led to a purchase. oort clean cannot see a purchase itself, so that count stays 0. The counts are kept on this Mac. Nothing is sent: no sender exists yet, and when one does, it will send only the lines below.")
                .padding(.vertical, Space.xs)
            ForEach(OfferEvent.allCases, id: \.self) { e in
                HStack(spacing: Space.s) {
                    Text(e.title).font(TypeStyle.body)
                    Spacer(minLength: Space.m)
                    Text(services.offerCounter.payload(e)).font(.system(size: TypeStyle.bodySize, design: .monospaced))
                        .foregroundStyle(Palette.secondaryText)
                        .lineLimit(1)
                    Text("\(services.offerCounter.count(e))").font(TypeStyle.amount).frame(minWidth: Space.xl, alignment: .trailing)
                }
                .frame(height: Size.textRow)
            }
        }
    }

    private func set(_ v: Bool) {
        services.prefs.set(Prefs.showOortOffer, v)
        app.files.offerEnabled = v
        if !v { app.files.closeOffer() }
    }
}
