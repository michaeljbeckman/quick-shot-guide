import Testing
import Foundation
@testable import QuickShotGuideKit

@Suite struct SensitiveTextTests {
    func kinds(_ s: String) -> [SensitiveText.Kind] { SensitiveText.matches(in: s).map(\.kind) }
    func found(_ s: String) -> [String] { SensitiveText.matches(in: s).map { String(s[$0.range]) } }

    @Test func emails() {
        #expect(found("Send it to pat.lee+bills@example.co.uk today") == ["pat.lee+bills@example.co.uk"])
    }

    @Test func phones() {
        #expect(kinds("Call (313) 555-0142 for help") == [.phone])
        #expect(kinds("Order 12 items") == [])
    }

    @Test func cardsMustPassTheChecksum() {
        #expect(found("Card 4111 1111 1111 1111 exp 04/29") == ["4111 1111 1111 1111"])
        #expect(kinds("Invoice 4111 1111 1111 1112") .contains(.card) == false)
        #expect(SensitiveText.luhn("378282246310005"))
    }

    @Test func ssn() {
        #expect(kinds("SSN 078-05-1120 on file") == [.ssn])
    }

    @Test func ordinaryWordsAreLeftAlone() {
        #expect(kinds("Click New Invoice, then choose Every Week from the list.") == [])
        #expect(kinds("Version 26.1 released on 11/18/2026") == [])
    }
}
