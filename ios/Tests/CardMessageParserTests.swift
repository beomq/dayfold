import Foundation
import XCTest
@testable import Dayfold

final class CardMessageParserTests: XCTestCase {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return value
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private let sample = """
    [Web발신]
    예시카드(1234) 승인
    홍*동님
    12,500원 일시불
    12/03 12:40
    소담 식당
    누적 230,000원
    """

    private func parse(_ text: String, receivedAt: Date? = nil) throws -> ParsedCardPayment {
        try CardMessageParser.parse(text, receivedAt: receivedAt ?? date(2026, 12, 3, 13, 0))
    }

    func testDomesticApprovalWhilePhoneIsAbroadUsesKoreanClock() throws {
        let iso = ISO8601DateFormatter()
        let received = try XCTUnwrap(iso.date(from: "2026-12-02T19:42:00-08:00"))
        let expected = try XCTUnwrap(iso.date(from: "2026-12-03T03:40:00Z"))
        XCTAssertEqual(try CardMessageParser.parse(sample, receivedAt: received).paidAt, expected)
    }

    func testApprovalSelectsOnlyPaidAmountAndKeepsNoRawTextInFingerprint() throws {
        let result = try parse(sample)
        XCTAssertEqual(result.amount, 12_500)
        XCTAssertEqual(result.merchant, "소담 식당")
        XCTAssertEqual(result.paidAt, date(2026, 12, 3, 12, 40))
        XCTAssertTrue(result.fingerprint.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil)
        let repeated = sample.replacingOccurrences(of: "\n", with: "  ")
        XCTAssertEqual(try parse(repeated, receivedAt: date(2026, 12, 4, 18, 0)).fingerprint, result.fingerprint)
        XCTAssertNotEqual(try parse(sample.replacingOccurrences(of: "(1234)", with: "(9876)")).fingerprint,
                          result.fingerprint)
    }

    func testAmountAfterTimeAndLabeledMerchant() throws {
        let inline = "예시1234승인 12/03 12:40 48000원 (무이자 3개월) 돌담 서점 잔액 22,100원"
        XCTAssertEqual(try parse(inline).merchant, "돌담 서점")
        XCTAssertEqual(try parse(inline).amount, 48_000)
        let labeled = "예시카드 승인\n가맹점: 별빛 카페\n승인금액: 4,000원\n2024-05-01 14:35"
        XCTAssertEqual(try parse(labeled).merchant, "별빛 카페")
        XCTAssertEqual(try parse(labeled).paidAt, date(2024, 5, 1, 14, 35))
    }

    func testNewYearRolloverAndAmbiguousYearAreHandledConservatively() throws {
        let january = date(2027, 1, 1, 0, 5)
        let template = "예시카드 승인 1,000원 %@ 샘플상점"
        XCTAssertEqual(try parse(String(format: template, "12/31 23:58"), receivedAt: january).paidAt,
                       date(2026, 12, 31, 23, 58))
        for stamp in ["03/31 14:00", "12/32 14:00", "12/31 28:40", "12/03", "2027-02-29 12:34"] {
            XCTAssertThrowsError(try parse(String(format: template, stamp), receivedAt: january), stamp)
        }
    }

    func testYearlessFingerprintFollowsThePaymentYearAcrossAnnualRenewal() throws {
        let text = "예시카드 승인 12/31 23:58 5,500원 한해 이용권"
        let december = try parse(text, receivedAt: date(2026, 12, 31, 23, 59))
        let januaryRetry = try parse(text, receivedAt: date(2027, 1, 1, 0, 5))
        let nextRenewal = try parse(text, receivedAt: date(2027, 12, 31, 23, 59))
        XCTAssertEqual(december.fingerprint, januaryRetry.fingerprint)
        XCTAssertNotEqual(december.fingerprint, nextRenewal.fingerprint)
    }

    func testInlineMerchantStopsBeforeTimestampOrAmountInEitherOrder() throws {
        for suffix in ["12/03 12:40 12,500원", "결제시각: 12/03 12:40 승인금액: 12,500원",
                       "12,500원 12/03 12:40", "승인금액: 12,500원 12/03 12:40"] {
            let text = "예시카드 승인 가맹점: 별빛카페 2호점 " + suffix
            XCTAssertEqual(try parse(text).merchant, "별빛카페 2호점", suffix)
        }
        XCTAssertThrowsError(try parse("예시카드 승인 가맹점: 결제시각: 12/03 12:40 12,500원"))
        XCTAssertThrowsError(try parse("예시카드 사칭 주의: 승인 가맹점: 별빛카페 12/03 12:40 12,500원"))
    }

    func testAmbiguousNonPurchaseAndSensitiveMessagesAreNotImported() {
        for phrase in ["승인취소", "승인 거절", "입금", "인증번호", "승인 예정", "USD 10 승인", "해외 승인", "결제 실패"] {
            XCTAssertThrowsError(try parse(sample.replacingOccurrences(of: "승인", with: phrase)), phrase)
        }
        for replacement in ["누적 12,500원", "12,34원", "12,500원 500원", "12,500달러", "0원", "-12,500원"] {
            XCTAssertThrowsError(try parse(sample.replacingOccurrences(of: "12,500원", with: replacement)), replacement)
        }
        XCTAssertThrowsError(try parse(sample.replacingOccurrences(of: "소담 식당", with: "")))
        XCTAssertThrowsError(try parse(sample.replacingOccurrences(of: "12/03 12:40", with: "12/03 12:40 12/03 12:45")))
    }

    func testShortcutCanDistinguishMissingBodyAndSenderOnlyFromUnsupportedContent() throws {
        let cases: [(String, CardMessageParser.ParseError)] = [
            ("\n  ", .missingBody),
            ("+82 1577-0000", .senderNumberOnly),
            ("1577-0000", .senderNumberOnly),
            ("15770000", .senderNumberOnly),
            ("카드 승인취소 1,500원", .notDomesticApproval)
        ]
        for (input, expected) in cases {
            XCTAssertThrowsError(try parse(input)) { error in
                XCTAssertEqual(error as? CardMessageParser.ParseError, expected)
                XCTAssertFalse(error.localizedDescription.contains("1577"))
            }
        }
        XCTAssertEqual(try parse(sample + "\n고객센터 1577-0000").merchant, "소담 식당")
    }
}
