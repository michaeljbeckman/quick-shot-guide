import Testing
import Foundation
import CoreGraphics
@testable import QuickShotGuideKit

/// Colours with meaning: a warning is red, the thing to do green, a tip yellow, info blue.
@Suite struct MeaningColourTests {
    static let page = ClickCaptionTests.page
    static let prefs = MarkPreferences(auto: .box, colorHex: "", spoken: true)
    static let onSave = CGPoint(x: 0.71, y: 0.85)

    @Test func wordsToColours() {
        for (word, hex) in [("important", "FF3B30"), ("warning", "FF3B30"), ("careful", "FF3B30"), ("don't", "FF3B30"), ("do not", "FF3B30"),
                            ("click here", "34C759"), ("do this", "34C759"), ("this one", "34C759"), ("correct", "34C759"),
                            ("note", "FFCC00"), ("tip", "FFCC00"), ("heads up", "FFCC00"),
                            ("info", "0A84FF"), ("optional", "0A84FF")] {
            #expect(SpokenMarkup.meaningColour(word) == hex, "\(word)")
        }
        #expect(SpokenMarkup.meaningColour("notes") == nil)
    }

    @Test func aMeaningAloneIsMarkupAtTheClick() throws {
        for (said, hex) in [("warning here", "FF3B30"), ("Important, this.", "FF3B30"), ("tip here", "FFCC00"), ("Info there", "0A84FF"),
                            ("this one", "34C759"), ("Click here.", "34C759"), ("do this", "34C759")] {
            let plan = SpokenMarkup.plan(spoken: said, text: Self.page, preferences: Self.prefs, hasClick: true, focus: Self.onSave)
            let mark = try #require(plan.marks.first, "\(said)")
            #expect(plan.marks.count == 1 && mark.kind == .box && mark.color == hex, "\(said)")
            #expect(plan.missed.isEmpty, "\(said)")
            #expect(plan.caption == "Click Save", "\(said) → \(plan.caption)")
        }
    }

    @Test func aMeaningOnANamedThing() throws {
        let plan = SpokenMarkup.plan(spoken: "Careful on Notifications", text: Self.page, preferences: Self.prefs)
        let mark = try #require(plan.marks.first)
        #expect(mark.kind == .box && mark.color == "FF3B30")
        #expect(SpokenMarkup.request("tip on the Save button")?.target == "Save button")
    }

    @Test func aMeaningAsTheColour() {
        #expect(SpokenMarkup.request("circle Save as a warning")?.colorHex == "FF3B30")
        #expect(SpokenMarkup.request("box it as optional")?.colorHex == "0A84FF")
        #expect(SpokenMarkup.request("arrow to Save as a tip")?.colorHex == "FFCC00")
        #expect(SpokenMarkup.request("circle Save in green")?.colorHex == "34C759")   // plain colours still work
    }

    @Test func badges() throws {
        #expect(SpokenMarkup.request("number this") == MarkRequest(action: .mark(.number), target: "", colorHex: nil, number: nil, certain: true, named: false))
        #expect(SpokenMarkup.request("badge it 3")?.number == 3)
        #expect(SpokenMarkup.request("badge it number two")?.number == 2)
        #expect(SpokenMarkup.request("badge Save")?.target == "Save")
        let plan = SpokenMarkup.plan(spoken: "number this", text: Self.page, preferences: Self.prefs, nextNumber: 4, hasClick: true, focus: Self.onSave)
        let mark = try #require(plan.marks.first)
        #expect(mark.kind == .number && mark.number == 4)
    }

    @Test func arrows() {
        #expect(SpokenMarkup.request("arrow to Save")?.action == .mark(.arrow))
        #expect(SpokenMarkup.request("arrow here")?.action == .mark(.arrow))
    }

    /// Ordinary captions with these words stay captions.
    @Test func ordinaryCaptionsStay() {
        for said in ["Click Save to keep your notes", "Read the important notice", "This is optional", "Click the Info tab",
                     "Make sure the total is correct", "Note the order number", "Click here to sign in"] {
            #expect(!SpokenMarkup.asksForMarkup(said), "\(said)")
        }
    }
}
