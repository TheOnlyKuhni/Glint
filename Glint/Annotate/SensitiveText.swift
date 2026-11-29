import AppKit
@preconcurrency import Vision

/// The kinds of sensitive information Auto Redact looks for. Which ones are on is remembered across Glint.
nonisolated enum SensitiveKind: String, CaseIterable, Identifiable, Sendable {
    case email, phone, address, card, iban, secret, password, ipAddress, idNumber, date, link, face

    var id: String { rawValue }

    var title: String {
        switch self {
        case .email: "Email Addresses"
        case .phone: "Phone Numbers"
        case .address: "Postal Addresses"
        case .card: "Card Numbers"
        case .iban: "IBANs"
        case .secret: "API Keys & Tokens"
        case .password: "Passwords"
        case .ipAddress: "IP Addresses"
        case .idNumber: "Social Security Numbers"
        case .date: "Dates"
        case .link: "Links"
        case .face: "Faces"
        }
    }

    /// Dates, links and faces are often the point of a screenshot (or just a timestamp), so they're off until turned on.
    var onByDefault: Bool { ![.date, .link, .face].contains(self) }

    private static let key = "redact.autoKinds"

    /// The kinds that are on (the defaults until the menu is first used).
    static var enabled: Set<SensitiveKind> {
        get {
            guard let raw = UserDefaults.standard.stringArray(forKey: key) else { return Set(allCases.filter(\.onByDefault)) }
            return Set(raw.compactMap(SensitiveKind.init(rawValue:)))
        }
        set { UserDefaults.standard.set(allCases.filter(newValue.contains).map(\.rawValue), forKey: key) }
    }
}

/// Finds sensitive information in a screenshot's recognized text (and, if asked, faces in the image), as boxes in
/// image points (top-left origin) for Redact objects. Everything runs on the device.
nonisolated enum SensitiveText {
    /// The text's line `lines` (each line's words, which know their line's text), searched as one text so a match may
    /// run over several lines (a postal address). One box per line a match touches.
    static func boxes(in lines: [[TextRecognizer.Word]], kinds: Set<SensitiveKind>) -> [CGRect] {
        var text = ""
        var starts: [Int] = []
        for line in lines {
            starts.append((text as NSString).length)
            text += (line.first?.lineText ?? "") + "\n"
        }
        let ranges = matches(in: text, kinds: kinds)
        var boxes: [CGRect] = []
        for range in ranges {
            for (i, line) in lines.enumerated() {
                let length = ((line.first?.lineText ?? "") as NSString).length
                let lo = max(range.location - starts[i], 0), hi = min(range.location + range.length - starts[i], length)
                guard lo < hi else { continue }
                let words = line.filter { $0.start < hi && $0.end > lo }
                guard var box = words.first?.rect else { continue }
                for w in words.dropFirst() { box = box.union(w.rect) }
                boxes.append(box.insetBy(dx: -2, dy: -1))
            }
        }
        return merged(boxes)
    }

    /// Faces in the image, in image points.
    static func faces(in image: CGImage, scale: CGFloat) -> [CGRect] {
        let request = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: image).perform([request])
        let w = CGFloat(image.width) / scale, h = CGFloat(image.height) / scale
        return (request.results ?? []).map { f in
            let b = f.boundingBox
            // Vision's face box is tight; a little more covers hair and chin.
            return CGRect(x: b.minX * w, y: (1 - b.maxY) * h, width: b.width * w, height: b.height * h).insetBy(dx: -b.width * w * 0.15, dy: -b.height * h * 0.2)
        }
    }

    // MARK: Matching

    /// The UTF-16 ranges of everything of `kinds` in `text`.
    static func matches(in text: String, kinds: Set<SensitiveKind>) -> [NSRange] {
        let ns = text as NSString
        let all = NSRange(location: 0, length: ns.length)
        var found: [NSRange] = []

        func regex(_ pattern: String, options: NSRegularExpression.Options = [], group: Int = 0, keep: (String) -> Bool = { _ in true }) {
            guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            for m in re.matches(in: text, range: all) {
                let r = m.range(at: group)
                guard r.location != NSNotFound, keep(ns.substring(with: r)) else { continue }
                found.append(r)
            }
        }

        if kinds.contains(.email) {
            regex(#"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, options: .caseInsensitive)
        }
        var detectorTypes: NSTextCheckingResult.CheckingType = []
        if kinds.contains(.phone) { detectorTypes.insert(.phoneNumber) }
        if kinds.contains(.address) { detectorTypes.insert(.address) }
        if kinds.contains(.link) { detectorTypes.insert(.link) }
        if kinds.contains(.date) { detectorTypes.insert(.date) }
        if !detectorTypes.isEmpty, let detector = try? NSDataDetector(types: detectorTypes.rawValue) {
            for m in detector.matches(in: text, range: all) {
                switch m.resultType {
                case .phoneNumber:
                    // Not dates, versions or short numbers: a phone number has 7 to 15 digits.
                    let digits = ns.substring(with: m.range).filter(\.isNumber).count
                    if (7...15).contains(digits) { found.append(m.range) }
                case .link:
                    if let url = m.url, url.scheme != "mailto" { found.append(m.range) }
                case .date:
                    // Written dates ("12 May 2024", "May 12", "12/05/24", "2024-05-12"), with a time if one follows;
                    // not words alone ("today", "Monday") or a time alone.
                    let s = ns.substring(with: m.range)
                    if s.contains(where: \.isNumber), !s.contains(where: \.isLetter) ? s.contains(where: { "./-".contains($0) }) : true,
                       !Self.isTimeOnly(s) { found.append(m.range) }
                default:
                    found.append(m.range)
                }
            }
        }
        if kinds.contains(.card) {
            regex(#"(?<![\d])(?:\d[ -]?){12,18}\d(?![\d])"#) { luhn($0.filter(\.isNumber)) }
        }
        if kinds.contains(.iban) {
            regex(#"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]){11,30}\b"#) { validIBAN($0) }
        }
        if kinds.contains(.secret) {
            for pattern in [
                #"\b(?:sk|pk|rk)[-_][A-Za-z0-9_-]{16,}"#,               // Stripe, OpenAI, Anthropic …
                #"\bgh[pousr]_[A-Za-z0-9]{20,}"#,                      // GitHub tokens
                #"\bgithub_pat_[A-Za-z0-9_]{20,}"#,
                #"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"#,                     // AWS access keys
                #"\bAIza[0-9A-Za-z_-]{30,}"#,                          // Google API keys
                #"\bxox[abprs]-[A-Za-z0-9-]{10,}"#,                    // Slack
                #"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}"#,  // JWTs
                #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#,
            ] { regex(pattern) }
            // Long random strings: 24+ characters of letters and digits mixed.
            regex(#"(?<![A-Za-z0-9_/.-])[A-Za-z0-9_+/=-]{24,}(?![A-Za-z0-9_/.-])"#) { looksRandom($0) }
        }
        if kinds.contains(.password) {
            // The value after a label ("Password: …", "API key = …").
            regex(#"\b(?:password|passwort|passcode|kennwort|pwd|pin|secret|token|api[ _-]?key)\s*[:=]\s*(\S+)"#,
                  options: .caseInsensitive, group: 1)
        }
        if kinds.contains(.ipAddress) {
            regex(#"\b(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)\b"#)
            regex(#"\b(?:[0-9a-f]{1,4}:){4,7}[0-9a-f]{1,4}\b"#, options: .caseInsensitive)
        }
        if kinds.contains(.date) {
            // Numeric dates the detector can miss: 12.05.2024, 2024-05-12, 12/05/2024, 05/2024.
            regex(#"\b(?:\d{1,2}[./-]\d{1,2}[./-](?:\d{4}|\d{2})|\d{4}[./-]\d{1,2}[./-]\d{1,2}|\d{1,2}/\d{4})\b"#) { s in
                let parts = s.split(whereSeparator: { "./-".contains($0) }).compactMap { Int($0) }
                return parts.contains { $0 >= 1900 && $0 <= 2100 } || (parts.count == 3 && parts[0] <= 31 && parts[1] <= 12)
            }
        }
        if kinds.contains(.idNumber) {
            regex(#"\b\d{3}-\d{2}-\d{4}\b"#)
        }
        return found
    }

    /// "10:30", "Monday at 3 pm": no number left once the times are taken out, so no calendar date.
    static func isTimeOnly(_ s: String) -> Bool {
        let rest = s.replacingOccurrences(of: #"\d{1,2}(?::\d{2}){1,2}|\d{1,2}\s*[ap]\.?m\.?"#, with: "",
                                          options: [.regularExpression, .caseInsensitive])
        return !rest.contains(where: \.isNumber)
    }

    static func luhn(_ digits: String) -> Bool {
        let d = digits.compactMap(\.wholeNumberValue)
        guard (13...19).contains(d.count) else { return false }
        var sum = 0
        for (i, n) in d.reversed().enumerated() {
            if i % 2 == 1 { let x = n * 2; sum += x > 9 ? x - 9 : x } else { sum += n }
        }
        return sum % 10 == 0
    }

    static func validIBAN(_ s: String) -> Bool {
        let iban = s.replacingOccurrences(of: " ", with: "").uppercased()
        guard (15...34).contains(iban.count) else { return false }
        let moved = iban.dropFirst(4) + iban.prefix(4)
        var remainder = 0
        for c in moved {
            guard let v = c.wholeNumberValue ?? (c.isLetter ? Int(c.asciiValue ?? 0) - 55 : nil) else { return false }
            for digit in String(v) { remainder = (remainder * 10 + digit.wholeNumberValue!) % 97 }
        }
        return remainder == 1
    }

    /// Mixed letters and digits with no long runs of plain words: a key, not a file name or a long word.
    static func looksRandom(_ s: String) -> Bool {
        let digits = s.filter(\.isNumber).count, letters = s.filter(\.isLetter).count
        let upper = s.filter(\.isUppercase).count, lower = s.filter(\.isLowercase).count
        guard digits >= 3, letters >= 6 else { return false }
        // A hex hash (a commit, a checksum) or mixed-case letters with digits.
        let hex = s.allSatisfy(\.isHexDigit)
        return hex || (upper >= 2 && lower >= 2)
    }

    /// Overlapping boxes on the same line become one (boxes on lines above each other stay apart, so the text between
    /// two finds on neighboring lines isn't covered).
    static func merged(_ boxes: [CGRect]) -> [CGRect] {
        func sameLine(_ a: CGRect, _ b: CGRect) -> Bool {
            a.intersects(b) && a.intersection(b).height > min(a.height, b.height) / 2
        }
        var result: [CGRect] = []
        for box in boxes {
            var b = box
            while let i = result.firstIndex(where: { sameLine($0, b) }) { b = b.union(result.remove(at: i)) }
            result.append(b)
        }
        return result
    }
}
