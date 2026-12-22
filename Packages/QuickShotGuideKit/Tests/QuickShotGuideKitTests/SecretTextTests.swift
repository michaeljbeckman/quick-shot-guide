import Testing
import Foundation
@testable import QuickShotGuideKit

/// Secrets on screen: password dots, keys and tokens, one-time codes, IBANs. Every value here is a documented
/// example or made up in the test; none is real.
@Suite struct SecretTextTests {
    static func kinds(_ s: String) -> [SensitiveText.Kind] { SensitiveText.matches(in: s).map(\.kind) }
    static func found(_ s: String, _ kind: SensitiveText.Kind) -> [String] {
        SensitiveText.matches(in: s).filter { $0.kind == kind }.map { String(s[$0.range]) }
    }

    @Test func passwordDots() {
        #expect(Self.kinds("••••••••••") == [.password])
        #expect(Self.kinds("Password  ●●●●●●●●") == [.password])
        #expect(Self.kinds("**********") == [.password])
        #expect(Self.kinds("..........") == [.password])
        #expect(Self.kinds("Loading...").isEmpty)
        #expect(Self.kinds("• Item one").isEmpty)
    }

    @Test func keysAndTokens() {
        let github = "gh" + "p_" + String(repeating: "A1b2", count: 9)
        let slack = "xox" + "b-" + "0000-EXAMPLE-not-a-token"
        #expect(Self.found("Key: sk-test-EXAMPLE0000000000000000", .apiKey) == ["sk-test-EXAMPLE0000000000000000"])
        #expect(Self.found("token \(github) copied", .apiKey) == [github])
        #expect(Self.found(slack, .apiKey) == [slack])
        #expect(Self.found("aws_access_key_id = AKIAIOSFODNN7EXAMPLE", .apiKey) == ["AKIAIOSFODNN7EXAMPLE"])
        let hex = String(repeating: "3f9a", count: 8)
        #expect(Self.found("secret \(hex)", .apiKey) == [hex])
        let b64 = "Zm9vYmFyQmF6UXV4MTIzNDU2Nzg5"
        #expect(Self.found("Bearer \(b64)", .apiKey) == [b64])
    }

    @Test func oneTimeCodes() {
        #expect(Self.found("Your verification code is 482913", .oneTimeCode) == ["482913"])
        #expect(Self.found("OTP: 5521", .oneTimeCode) == ["5521"])
        #expect(Self.found("Enter code 123 456 to sign in", .oneTimeCode) == ["123 456"])
        #expect(Self.found("Order 482913 shipped", .oneTimeCode).isEmpty)
    }

    @Test func ibans() {
        #expect(Self.found("IBAN GB82 WEST 1234 5698 7654 32", .iban) == ["GB82 WEST 1234 5698 7654 32"])
        #expect(Self.found("DE89370400440532013000", .iban) == ["DE89370400440532013000"])
        #expect(Self.found("GB82 WEST 1234 5698 7654 33", .iban).isEmpty)   // wrong check digits
        #expect(SensitiveText.iban("GB82WEST12345698765432"))
    }

    @Test func ordinaryTextIsLeftAlone() {
        for s in ["Click Create PR", "github.com/example/shop-app/pull/12", "Internationalization settings",
                  "The quick brown fox jumps over the lazy dog", "Version 1.1 (16)", "Wi-Fi password", "PIN entry",
                  "authentication-configuration-options", "UserProfileSettingsViewController"] {
            #expect(Self.kinds(s).isEmpty, "\(s) → \(Self.kinds(s))")
        }
    }
}
