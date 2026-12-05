// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import AppKit
import SwiftUI

/// Settings: what the app may see, the keep and skip lists, whether removed things are kept for 7 days, the one
/// switch for the offer of oort, and what the app counts, with the counts and exactly what a sender would send.
/// Nothing is sent (SPEC section 7).
public struct SettingsView: View {
    var app: AppModel
    @State private var enabled: Bool = OortOffer.isEnabled
    @State private var keeps = false
    @State private var lists: PersonalListsModel

    public init(app: AppModel) {
        self.app = app
        let lists = PersonalListsModel(store: app.files.services.personalLists, home: app.files.services.home)
        // A change reaches the Overview, Junk and Files at once, without a relaunch.
        lists.onChange = { [weak app] skipChanged in Task { await app?.personalListsChanged(skipChanged: skipChanged) } }
        _lists = State(initialValue: lists)
        _keeps = State(initialValue: app.keepsRemoved)
    }

    static let keepTitle = "Keep removed things for 7 days"
    static let keepLine = "They can be put back. The space is freed after 7 days, or when you say."

    private func setKeeps(_ v: Bool) {
        keeps = v
        app.keepsRemoved = v
    }

    private func setEnabled(_ v: Bool) {
        enabled = v
        UserDefaults.standard.set(v, forKey: OortOffer.enabledKey)
        app.files.offerEnabled = v
        if !v { app.files.closeOffer() }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            // Changing it shows the choice in the main window; Settings closes so the choice is in view.
            AccessSettings(access: app.access) { NSApp.keyWindow?.close() }
            KeepSettings(model: lists)
            // Off by default (the owner, 2026-12-05): a clean frees the space at once. On: removed things are held.
            HStack(alignment: .top, spacing: Space.s) {
                CheckBox(state: keeps ? .on : .off) { setKeeps(!keeps) }
                    .padding(.top, 2)
                    .accessibilityLabel(Self.keepTitle)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(Self.keepTitle).font(TypeStyle.medium)
                    Text(Self.keepLine)
                        .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .onTapGesture { setKeeps(!keeps) }
            }
            HStack(alignment: .top, spacing: Space.s) {
                CheckBox(state: enabled ? .on : .off) { setEnabled(!enabled) }
                    .padding(.top, 2)
                    .accessibilityLabel("Show the offer of oort next to your own files")
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text("Show the offer of oort next to your own files").font(TypeStyle.medium)
                    Text("In Files, and in one line of the Overview when your own files take the most room. Never in Junk or Apps.")
                        .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .onTapGesture { setEnabled(!enabled) }
            }
            VStack(alignment: .leading, spacing: Space.s) {
                Text("What this app counts").font(TypeStyle.heading)
                Text("Three events, with no identifier, size, file name or time: the offer of oort was shown (once per launch), it was pressed, and it led to a purchase. oort clean cannot see a purchase itself, so that count stays 0. The counts are kept on this Mac. Nothing is sent: no sender exists yet, and when one does, it will send only the lines below.")
                    .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Box {
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        ForEach(OfferEvent.allCases, id: \.self) { e in
                            HStack(spacing: Space.s) {
                                Text(e.title).font(TypeStyle.body)
                                Spacer(minLength: Space.m)
                                Text(app.files.services.offerCounter.payload(e)).font(.system(size: TypeStyle.bodySize, design: .monospaced))
                                    .foregroundStyle(Palette.secondaryText)
                                Text("\(app.files.services.offerCounter.count(e))").font(TypeStyle.amount).frame(minWidth: Space.xl, alignment: .trailing)
                            }
                            .frame(height: Size.textRow)
                        }
                    }
                }
            }
        }
        .padding(Space.l)
        .frame(width: 520, alignment: .topLeading) // off-scale: the Settings window's width
        .foregroundStyle(Palette.text)
    }
}
