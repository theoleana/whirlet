import Foundation
import NaturalLanguage

/// Finds what could be private in a text, on this Mac. It can only ever suggest: it misses some and takes others for private that aren't.
enum PrivateDetails {
    enum Kind: Int, CaseIterable, Comparable {
        case name, email, phone, address, postcode, nationalInsurance, sortCode, account, card, iban

        var words: String {
            switch self {
            case .name: "Name"
            case .email: "Email address"
            case .phone: "Phone number"
            case .address: "Address"
            case .postcode: "Postcode"
            case .nationalInsurance: "National Insurance number"
            case .sortCode: "Sort code"
            case .account: "Account number"
            case .card: "Card number"
            case .iban: "IBAN"
            }
        }

        static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
    }

    struct Match: Equatable {
        let kind: Kind
        let range: NSRange
    }

    /// In the order of the text. None overlaps another.
    static func find(in text: String) -> [Match] {
        let whole = text as NSString
        var found: [Match] = []
        func isFree(_ range: NSRange) -> Bool { !found.contains { NSIntersectionRange($0.range, range).length > 0 } }
        func add(_ kind: Kind, _ range: NSRange) { if range.length > 0, isFree(range) { found.append(Match(kind: kind, range: range)) } }
        func words(before range: NSRange, _ length: Int) -> String {
            let start = max(range.location - length, 0)
            return whole.substring(with: NSRange(location: start, length: range.location - start)).lowercased()
        }

        // The ones that can be checked come first, so that a card number isn't taken for a phone number.
        for range in matches(#"\b[\w.!#$%&'*+/=?^`{|}~-]+@[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?\.[A-Za-z]{2,}\b"#, text) { add(.email, range) }
        for range in matches(#"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){2,7}(?: ?[A-Z0-9]{1,4})?\b"#, text) {
            let near = words(before: range, 30).contains("iban")
            if let real = realIBAN(in: whole, range) { add(.iban, real) } else if near { add(.iban, range) }
        }
        for range in matches(#"(?<![\d-])\d(?:[ -]?\d){12,18}(?![\d-])"#, text) where isCard(whole.substring(with: range)) || words(before: range, 40).contains("card") { add(.card, range) }
        for range in matches(#"\b(?!BG|GB|KN|NK|NT|TN|ZZ)[A-CEGHJ-PR-TW-Z][A-CEGHJ-NPR-TW-Z] ?\d{2} ?\d{2} ?\d{2} ?[A-D]\b"#, text) { add(.nationalInsurance, range) }

        for range in matches(#"(?<![\d+(])(?:\+44[ -]?(?:\(0\)[ -]?)?|0044[ -]?|\(?0)\d[\d ()-]{6,13}\d(?!\d)"#, text) {
            var digits = whole.substring(with: range).filter(\.isNumber)
            for start in ["0044", "44"] where digits.hasPrefix(start) { digits = String(digits.dropFirst(start.count)); break }
            if digits.hasPrefix("0") { digits.removeFirst() }
            if (9...10).contains(digits.count) { add(.phone, range) }
        }

        for range in matches(#"(?<![\d/.-])\d{2}([ \u2010-\u2013-]?)\d{2}\1\d{2}(?![\d/-]|\.\d)"#, text) {
            let value = whole.substring(with: range), parts = value.split { !$0.isNumber }.compactMap { Int($0) }
            let after = whole.substring(with: NSRange(location: NSMaxRange(range), length: min(40, whole.length - NSMaxRange(range))))
            // "12-05-24" is more often a day than a sort code.
            let isDay = parts.count == 3 && ((1...31).contains(parts[0]) && (1...12).contains(parts[1]) || (1...12).contains(parts[1]) && (1...31).contains(parts[2]))
            let hasAccount = !matches(#"(?<!\d)\d{4} ?\d{4}(?!\d)"#, after).isEmpty
            if words(before: range, parts.count == 3 ? 80 : 30).contains("sort") || (parts.count == 3 && !isDay && (hasAccount || !value.contains(" "))) { add(.sortCode, range) }
        }
        let codes = found.filter { $0.kind == .sortCode }.map(\.range)
        for range in matches(#"(?<![\d/.-])\d{4} ?\d{4}(?![\d/-]|\.\d)"#, text) {
            let isBesideCode = codes.contains { max($0.location - NSMaxRange(range), range.location - NSMaxRange($0)) < 80 }
            if isBesideCode || !matches(#"\bacc(?:oun)?t?\b|a/c"#, words(before: range, 60), .caseInsensitive).isEmpty { add(.account, range) }
        }

        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType([.phoneNumber, .address]).rawValue)
        detector?.enumerateMatches(in: text, range: NSRange(location: 0, length: whole.length)) { result, _, _ in
            guard let result else { return }
            if result.resultType == .address { add(.address, result.range) } else if whole.substring(with: result.range).filter(\.isNumber).count >= 9 { add(.phone, result.range) }
        }
        for range in matches(#"\b(?:GIR ?0AA|[A-PR-UWYZ](?:[0-9]{1,2}|[A-HK-Y][0-9](?:[0-9]|[ABEHMNPRV-Y])?|[0-9][A-HJKPS-UW]) ?[0-9][ABD-HJLNP-UW-Z]{2})\b"#, text) { add(.postcode, range) }

        // After a title or a label the name is clear, also where the Mac doesn't know it.
        let name = #"\p{Lu}[\p{L}'’.-]*(?:[ ]\p{Lu}[\p{L}'’-]*){0,3}"#
        for lead in [#"\b(?:Mr|Mrs|Ms|Miss|Mx|Dr|Prof|Sir)\.?[ ]"#, #"\bDear[ ](?!Sir|Madam|All|Team|Customer|Colleague|Mr|Ms|Miss|Mx|Dr|Prof)"#, #"\b(?:[Ff]ull |[Aa]ccount |[Ff]irst |[Ll]ast )?[Nn]ame:[ ]*(?!Mr|Ms|Miss|Mx|Dr|Prof)"#] {
            for range in matches(after: lead, name, text) { add(.name, range) }
        }
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
            if tag == .personalName, text[range].contains(where: \.isLetter), text[range].count > 1 { add(.name, NSRange(range, in: text)) }
            return true
        }
        return found.sorted { $0.range.location < $1.range.location }
    }

    /// The same name wherever else it stands, also in capitals. It is often recognised in one sentence and not in the next.
    static func places(of name: String, in text: String) -> [NSRange] {
        let parts = name.split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }
        guard !parts.isEmpty else { return [] }
        return matches(#"(?<![\p{L}\p{N}])"# + parts.joined(separator: #"\s+"#) + #"(?![\p{L}\p{N}])"#, text, name.count > 3 ? .caseInsensitive : [])
    }

    private static func matches(_ pattern: String, _ text: String, _ options: NSRegularExpression.Options = []) -> [NSRange] {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        return expression.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
    }

    /// Only the part after `lead`: looking behind doesn't work with words of any length.
    private static func matches(after lead: String, _ wanted: String, _ text: String) -> [NSRange] {
        guard let expression = try? NSRegularExpression(pattern: "(?:\(lead))(\(wanted))") else { return [] }
        return expression.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map { $0.range(at: 1) }
    }

    /// The check that every card number passes.
    static func isCard(_ text: String) -> Bool {
        let digits = text.compactMap(\.wholeNumberValue)
        guard (13...19).contains(digits.count), (2...6).contains(digits[0]) else { return false }
        return digits.reversed().enumerated().reduce(0) { $0 + ($1.offset % 2 == 0 ? $1.element : $1.element > 4 ? $1.element * 2 - 9 : $1.element * 2) } % 10 == 0
    }

    /// The part that passes the check of an IBAN, because a word in capitals may follow it.
    private static func realIBAN(in text: NSString, _ range: NSRange) -> NSRange? {
        var length = range.length
        while length >= 15 {
            let part = text.substring(with: NSRange(location: range.location, length: length))
            if part.last != " ", isIBAN(part) { return NSRange(location: range.location, length: length) }
            length -= 1
        }
        return nil
    }

    static func isIBAN(_ text: String) -> Bool {
        let letters = text.filter { $0 != " " }
        guard (15...34).contains(letters.count), letters.allSatisfy(\.isASCII) else { return false }
        var rest = 0
        for character in letters.dropFirst(4) + letters.prefix(4) {
            guard let value = character.isNumber ? character.wholeNumberValue : character.asciiValue.map({ Int($0) - 55 }), (0...35).contains(value) else { return false }
            rest = (rest * (value > 9 ? 100 : 10) + value) % 97
        }
        return rest == 1
    }
}
