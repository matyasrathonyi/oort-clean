// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import AppKit
import SwiftUI

/// One quiet section of Settings: what oort clean must never touch, and folders it must not read (SPEC section 3,
/// rule 11). Add through the open panel, remove with a button. No new tab.
struct KeepSettings: View {
    var model: PersonalListsModel

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Never touch").font(TypeStyle.heading)
            if let p = model.problem {
                Text(p).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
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
        VStack(alignment: .leading, spacing: Space.xxs) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(title).font(TypeStyle.medium)
                    Text(line).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                }
                Spacer(minLength: Space.m)
                QuietButton(title: "Add", enabled: model.problem == nil, action: add)
            }
            ForEach(paths, id: \.self) { p in
                HStack(spacing: Space.s) {
                    Text(model.display(p)).font(TypeStyle.body).lineLimit(1).truncationMode(.head)
                        .help(model.display(p))
                    Spacer(minLength: Space.m)
                    QuietButton(title: "Remove", enabled: model.problem == nil) { remove(p) }
                }
                .frame(height: Size.textRow)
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
