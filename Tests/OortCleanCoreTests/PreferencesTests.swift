// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// Each preference has one definition (key, default, type); a malformed stored value reads as the default; storing
// the default removes the key; a read-only store never writes (docs/SPEC.md section 9).

import Foundation
@testable import OortCleanCore
import Testing

@Suite struct PreferencesTests {
    @Test func defaultsWhenNothingIsStored() {
        let s = PreferenceStore.memory()
        #expect(s.get(Prefs.keepRemoved) == false)
        #expect(s.get(Prefs.showOortOffer) == true)
    }

    @Test func aSetValueIsReadBackAndTheDefaultRemovesTheKey() {
        let s = PreferenceStore.memory()
        s.set(Prefs.keepRemoved, true)
        #expect(s.get(Prefs.keepRemoved))
        #expect(s.raw(Prefs.keepRemoved.key) as? Bool == true)
        s.set(Prefs.keepRemoved, false)
        #expect(s.raw(Prefs.keepRemoved.key) == nil)
        s.set(Prefs.showOortOffer, false)
        s.reset(Prefs.showOortOffer)
        #expect(s.get(Prefs.showOortOffer) == true && s.raw(Prefs.showOortOffer.key) == nil)
    }

    @Test func malformedValuesReadAsTheDefault() {
        let s = PreferenceStore.memory()
        for bad: Any in ["yes", NSNumber(value: 1), NSNumber(value: 2.5), [1, 2], ["a": true], Data([1])] {
            s.setRaw(Prefs.showOortOffer.key, bad)
            #expect(s.get(Prefs.showOortOffer) == true, "\(bad) read as \(s.get(Prefs.showOortOffer))")
            s.setRaw(Prefs.keepRemoved.key, bad)
            #expect(s.get(Prefs.keepRemoved) == false, "\(bad) read as \(s.get(Prefs.keepRemoved))")
        }
        // A real boolean stored through UserDefaults' bridging is read.
        s.setRaw(Prefs.keepRemoved.key, NSNumber(value: true))
        #expect(s.get(Prefs.keepRemoved) == true)
    }

    @Test func numbersOutOfRangeOrNotAChoiceReadAsTheDefault() {
        let p = Preference.int("T.int", 5, in: 1...10)
        let c = Preference.choice("T.choice", 365, of: [182, 365, 730])
        let s = PreferenceStore.memory()
        for (v, want) in [(NSNumber(value: 7), 7), (NSNumber(value: 0), 5), (NSNumber(value: 11), 5), (NSNumber(value: 7.5), 5),
                          (NSNumber(value: true), 5)] as [(NSNumber, Int)] {
            s.setRaw(p.key, v)
            #expect(s.get(p) == want, "\(v)")
        }
        s.setRaw(p.key, "7")
        #expect(s.get(p) == 5)
        s.setRaw(c.key, 730)
        #expect(s.get(c) == 730)
        s.setRaw(c.key, 400)
        #expect(s.get(c) == 365)
    }

    @Test func aMapOfSwitchesKeepsOnlyBooleans() {
        let f = Preference.flags("T.flags")
        let s = PreferenceStore.memory()
        s.setRaw(f.key, ["a": true, "b": NSNumber(value: 1), "c": "no", "d": false] as [String: Any])
        #expect(s.get(f) == ["a": true, "d": false])
        s.setRaw(f.key, "not a map")
        #expect(s.get(f) == [:])
    }

    @Test func aReadOnlyStoreNeverWrites() {
        let mem = PreferenceStore.memory()
        let ro = PreferenceStore(read: { mem.raw($0) }, write: { mem.setRaw($0, $1) }, writable: false)
        ro.set(Prefs.keepRemoved, true)
        ro.reset(Prefs.showOortOffer)
        #expect(mem.raw(Prefs.keepRemoved.key) == nil)
    }

    @Test func everyKeyIsUnique() {
        let keys = [Prefs.keepRemoved.key, Prefs.showOortOffer.key]
        #expect(Set(keys).count == keys.count)
    }
}
