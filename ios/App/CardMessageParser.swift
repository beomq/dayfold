import CryptoKit
import Foundation

struct ParsedCardPayment: Equatable {
    let amount: Int
    let merchant: String
    let paidAt: Date
    let fingerprint: String
}

enum CardMessageParser {
    enum ParseError: String, Codable, LocalizedError {
        case missingBody, senderNumberOnly, notDomesticApproval, unclearAmount, unclearTime, unclearMerchant

        var errorDescription: String? {
            switch self {
            case .missingBody:
                return "결제 문자 본문이 비어 있어요. 단축어에서는 결제 문자에 ‘메시지 → 콘텐츠’를 연결해 주세요."
            case .senderNumberOnly:
                return "전화번호 형식의 값만 받았어요. 결제 문자에는 ‘메시지 → 콘텐츠’를 선택해 주세요."
            case .notDomesticApproval:
                return "국내 원화 결제 승인 문자만 가져올 수 있어요. 필요한 지출은 직접 입력해 주세요."
            case .unclearAmount:
                return "결제 금액을 하나로 확인하기 어려워요. 금액을 확인해 직접 입력해 주세요."
            case .unclearTime:
                return "결제 날짜와 시각을 확인하기 어려워요. 오래된 문자는 연도까지 표시된 경우에만 가져올 수 있어요."
            case .unclearMerchant:
                return "사용처를 구분하기 어려워요. 가게와 금액을 직접 입력해 주세요."
            }
        }
    }

    private static let koreanPhoneNumber = pattern(#"\A(?:\+82[\p{Zs}-]?)?(?:1[568][0-9]{2}[\p{Zs}-]?[0-9]{4}|0?[1-6][0-9]?[\p{Zs}-]?[0-9]{3,4}[\p{Zs}-]?[0-9]{4})\z"#)
    private static let excluded = pattern(
        #"취소|거절|실패|미승인|승인\s*(?:예정|요청|대기|보류|불가)|입금|이체|환불|환급|인증|일회용|OTP|해외|외화|환산|광고|사칭|피싱|국제발신|[$€¥£]|(?<![A-Z])(?:USD|JPY|EUR|CNY|HKD|GBP|AUD|CAD)(?![A-Z])|달러|엔화|유로"#
    )
    private static let ancillaryLabel = #"누적|누계|합계|잔액|잔여|이용\s*가능|한도|포인트"#
    private static let ancillaryAmount = pattern(
        "(?:" + ancillaryLabel + #")(?:\s*(?:카드|승인|이용|결제|사용|금액|액|한도)){0,4}(?:\s*[:：])?\s*[0-9,]+\s*원"#
    )
    private static let money = pattern(#"(?<![0-9.,])([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)\s*원"#)
    private static let negativeMoney = pattern(#"[-−]\s*[0-9,]+\s*원"#)
    private static let clock = pattern(
        #"(?<![0-9./-])(?:(20[0-9]{2}|[0-9]{2})(?:[./-]|년\s*))?([0-9]{1,2})(?:[./-]|월\s*)([0-9]{1,2})(?:일)?\s+([0-9]{1,2}):([0-9]{2})(?::([0-9]{2}))?(?![0-9:])"#
    )
    private static let merchantLabel = pattern(#"(?:가맹점(?:명)?|사용처|이용처|상호(?:명)?)\s*[:：]\s*"#)
    private static let merchantEnd = pattern(
        "(?:" + ancillaryLabel + #"|(?:승인|결제|거래|이용)\s*(?:번호|금액|날짜|일자|일시|시각)|금액|날짜|일시)(?:\s*[:：0-9]|\s*$)|\r|\n"#
    )
    private static let installment = pattern(
        #"^\s*(?:\(?\s*(?:일시불|(?:무이자\s*)?(?:할부\s*)?[0-9]{1,2}\s*개월(?:\s*할부)?)\s*\)?\s*)+"#
    )
    private static let unsafeMerchant = pattern(#"[0-9]{7,}|[0-9]{2,4}[- ][0-9]{3,4}[- ][0-9]{4}|[*•]|https?://|승인|일시불|청구|카드번호|회원님|고객님|[0-9][,0-9]*\s*원"#)

    static func parse(_ text: String, receivedAt: Date = Date()) throws -> ParsedCardPayment {
        // Keep the original body in memory only. Persist just the parsed fields and an opaque replay key.
        guard text.utf8.count <= 8192 else { throw ParseError.notDomesticApproval }
        let body = text.precomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: "[Web발신]", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { throw ParseError.missingBody }
        guard body.contains("승인") else {
            if first(koreanPhoneNumber, in: body) != nil { throw ParseError.senderNumberOnly }
            throw ParseError.notDomesticApproval
        }
        guard first(excluded, in: body) == nil else { throw ParseError.notDomesticApproval }
        let normalized = ancillaryAmount.stringByReplacingMatches(in: body, range: fullRange(body), withTemplate: " ")
        let amounts = money.matches(in: normalized, range: fullRange(normalized))
        guard amounts.count == 1, let amountMatch = amounts.first,
              let digits = substring(normalized, amountMatch.range(at: 1)),
              let amount = Int(digits.replacingOccurrences(of: ",", with: "")), amount > 0, amount <= 999_999_999_999,
              first(negativeMoney, in: normalized) == nil else { throw ParseError.unclearAmount }

        let clocks = clock.matches(in: normalized, range: fullRange(normalized))
        guard clocks.count == 1, let stamp = clocks.first,
              let paymentDate = date(of: stamp, in: normalized, receivedAt: receivedAt) else {
            throw ParseError.unclearTime
        }
        guard let merchant = merchant(in: normalized, amount: amountMatch.range, timestamp: stamp.range) else {
            throw ParseError.unclearMerchant
        }

        let compactBody = body.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let replayKey = "\(paymentDate.year)\u{0}\(compactBody)"
        let digest = SHA256.hash(data: Data(replayKey.utf8))
        let fingerprint = digest.map { String(format: "%02x", $0) }.joined()
        return ParsedCardPayment(amount: amount, merchant: merchant, paidAt: paymentDate.instant, fingerprint: fingerprint)
    }

    private static func date(of stamp: NSTextCheckingResult, in text: String, receivedAt: Date) -> (instant: Date, year: Int)? {
        func part(_ index: Int) -> Int? { substring(text, stamp.range(at: index)).flatMap(Int.init) }
        guard let month = part(2), let day = part(3), let hour = part(4), let minute = part(5) else { return nil }
        var civil = Calendar(identifier: .gregorian)
        // Domestic card notices use Korean civil time even when the phone is abroad.
        civil.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let referenceYear = civil.component(.year, from: receivedAt)
        let year = part(1).map { $0 < 100 ? 2000 + $0 : $0 }
        let years = year.map { [$0] } ?? [referenceYear, referenceYear - 1]
        let oldestYearlessDate = civil.date(byAdding: .day, value: -45, to: receivedAt) ?? receivedAt
        for candidate in years {
            let components = DateComponents(year: candidate, month: month, day: day, hour: hour, minute: minute,
                                            second: part(6) ?? 0)
            guard components.isValidDate(in: civil), let date = civil.date(from: components),
                  date <= receivedAt.addingTimeInterval(5 * 60),
                  year != nil || date >= oldestYearlessDate else { continue }
            return (date, candidate)
        }
        return nil
    }

    private static func merchant(in text: String, amount: NSRange, timestamp: NSRange) -> String? {
        let labels = merchantLabel.matches(in: text, range: fullRange(text))
        guard labels.count <= 1 else { return nil }
        let offset = labels.first.map { NSMaxRange($0.range) } ?? max(NSMaxRange(amount), NSMaxRange(timestamp))
        let end = [amount.location, timestamp.location].filter { $0 >= offset }.min() ?? text.utf16.count
        let field = NSRange(location: offset, length: end - offset)
        let tail = (text as NSString).substring(with: field).trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutTerms = installment.stringByReplacingMatches(in: tail, range: fullRange(tail), withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stop = first(merchantEnd, in: withoutTerms)?.range.location ?? withoutTerms.utf16.count
        let name = (withoutTerms as NSString).substring(to: stop).trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...64).contains(name.count), name.rangeOfCharacter(from: .letters) != nil,
              first(unsafeMerchant, in: name) == nil else { return nil }
        return name
    }

    private static func pattern(_ source: String) -> NSRegularExpression {
        // Patterns are fixed expressions defined above; no message text is interpolated.
        try! NSRegularExpression(pattern: source, options: .caseInsensitive)
    }

    private static func fullRange(_ text: String) -> NSRange { NSRange(text.startIndex..., in: text) }
    private static func first(_ expression: NSRegularExpression, in text: String) -> NSTextCheckingResult? {
        expression.firstMatch(in: text, range: fullRange(text))
    }
    private static func substring(_ text: String, _ range: NSRange) -> String? {
        Range(range, in: text).map { String(text[$0]) }
    }
}
