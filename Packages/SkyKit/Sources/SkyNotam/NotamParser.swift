import Foundation
import SkyCore

/// Lenient parser for ICAO-format NOTAMs.
///
/// Accepts NOTAMs with or without the surrounding parentheses, items on one or
/// many lines, extra spaces, lowercase text, missing optional items and several
/// NOTAMs pasted into one string. It never traps: anything it cannot read is
/// reported in `Notam.parseIssues` or in `Report.failures`.
///
/// ```
/// (A1234/26 NOTAMN
/// Q) EBBU/QWPLW/IV/BO/W/000/095/5059N00508E002
/// A) EBBU B) 2612150800 C) 2612151600
/// D) DAILY 0800-1600
/// E) PJE WILL TAKE PLACE WI 2NM RADIUS OF SCHAFFEN AD
/// F) GND G) FL095)
/// ```
public enum NotamParser {
    /// Result of parsing a block of text that may contain several NOTAMs.
    public struct Report: Hashable, Sendable {
        /// NOTAMs read (possibly with `parseIssues`).
        public var notams: [Notam]
        /// Chunks that were not NOTAMs at all.
        public var failures: [Failure]
        public init(notams: [Notam] = [], failures: [Failure] = []) {
            self.notams = notams
            self.failures = failures
        }
    }

    /// A chunk of text that did not look like a NOTAM at all.
    public struct Failure: Hashable, Sendable {
        public var text: String
        public var reason: String
        public init(text: String, reason: String) {
            self.text = text
            self.reason = reason
        }
    }

    /// Parses the first NOTAM found in `text`.
    public static func parse(_ text: String) -> Notam? { parseReport(text).notams.first }

    /// Parses every NOTAM found in `text` (ignoring chunks that are not NOTAMs).
    public static func parseAll(_ text: String) -> [Notam] { parseReport(text).notams }

    /// Parses every NOTAM found in `text` and reports the chunks that could not be read.
    public static func parseReport(_ text: String) -> Report {
        var report = Report()
        for chunk in split(text) {
            switch parseSegment(chunk) {
            case .success(let n): report.notams.append(n)
            case .failure(let reason): report.failures.append(Failure(text: chunk, reason: reason.message))
            }
        }
        return report
    }

    /// Splits pasted text into one string per NOTAM. Splits on NOTAM headers
    /// (`A1234/26 NOTAMN`), or on repeated `Q)` items when headers are missing.
    public static func split(_ text: String) -> [String] {
        let (orig, u) = characters(text)
        guard !u.isEmpty else { return [] }
        var starts: [Int] = []
        var i = 0
        while i < u.count {
            if let h = scanHeader(u, at: i), startsNotam(u, header: h, at: i) {
                starts.append(openingParenthesis(before: i, in: u) ?? i)
                i = h.end
            } else {
                i += 1
            }
        }
        if starts.isEmpty {
            let qMarkers = itemMarkers(in: u, from: 0, to: u.count).filter { $0.letter == "Q" }.map(\.position)
            if qMarkers.count > 1 {
                starts = qMarkers.map { openingParenthesis(before: $0, in: u) ?? $0 }
            } else {
                let whole = String(orig).trimmingCharacters(in: .whitespacesAndNewlines)
                return whole.isEmpty ? [] : [whole]
            }
        }
        var chunks: [String] = []
        if let first = starts.first, first > 0 {
            // Text before the first header is kept only if it holds NOTAM items itself.
            if !itemMarkers(in: u, from: 0, to: first).isEmpty {
                chunks.append(String(orig[0..<first]))
            }
        }
        for (k, s) in starts.enumerated() {
            let e = k + 1 < starts.count ? starts[k + 1] : orig.count
            if e > s { chunks.append(String(orig[s..<e])) }
        }
        return chunks.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// Parses a Q-line such as `EBBU/QRTCA/IV/BO/W/000/045/5054N00429E005`
    /// (with or without the leading `Q)`), tolerating missing or empty fields.
    public static func parseQLine(_ text: String) -> NotamQLine? {
        var s = text.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("Q)") { s = String(s.dropFirst(2)) }
        let tokens = s.split(separator: "/", omittingEmptySubsequences: false)
            .map { String($0).filter { !$0.isWhitespace } }
        guard tokens.contains(where: { !$0.isEmpty }) else { return nil }
        var q = NotamQLine(raw: NotamTextUtil.collapseSpaces(s))
        var pointer = 0
        var recognised = 0
        for tok in tokens {
            if tok.isEmpty { pointer += 1; continue }
            // A bare radius after a coordinate without radius.
            if q.center != nil, q.radiusNM == nil, tok.count <= 3, tok.allSatisfy(\.isNotamDigit), let r = Double(tok) {
                q.radiusNM = r; recognised += 1; continue
            }
            var assigned = false
            for slot in min(8, max(0, pointer))..<8 where assign(tok, to: slot, in: &q) {
                pointer = slot + 1
                assigned = true
                recognised += 1
                break
            }
            if !assigned { pointer += 1 }
        }
        return recognised > 0 ? q : nil
    }

    /// Parses an item B/C date-time `yyMMddHHmm` (UTC). Also accepts a 12-digit
    /// `yyyyMMddHHmm`. Surrounding text (e.g. `EST`) is ignored.
    public static func parseDateTime(_ text: String) -> Date? {
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            guard chars[i].isNotamDigit else { i += 1; continue }
            var j = i
            while j < chars.count, chars[j].isNotamDigit { j += 1 }
            let run = chars[i..<j]
            if run.count == 10 || run.count == 12 {
                let digits = Array(run)
                let yearDigits = run.count == 12 ? 4 : 2
                guard let y = NotamTextUtil.int(digits[0..<yearDigits]),
                      let mo = NotamTextUtil.int(digits[yearDigits..<(yearDigits + 2)]),
                      let d = NotamTextUtil.int(digits[(yearDigits + 2)..<(yearDigits + 4)]),
                      let h = NotamTextUtil.int(digits[(yearDigits + 4)..<(yearDigits + 6)]),
                      let mi = NotamTextUtil.int(digits[(yearDigits + 6)..<(yearDigits + 8)]) else { return nil }
                return NotamUTC.date(year: yearDigits == 2 ? 2000 + y : y, month: mo, day: d, hour: h, minute: mi)
            }
            i = j
        }
        return nil
    }

    // MARK: - Segment parsing

    struct SegmentError: Error { var message: String }

    static func parseSegment(_ chunk: String) -> Result<Notam, SegmentError> {
        let raw = chunk.trimmingCharacters(in: .whitespacesAndNewlines)
        let (_, u) = characters(raw)
        guard !u.isEmpty else { return .failure(SegmentError(message: "Empty text")) }
        var issues: [NotamParseIssue] = []

        // Body bounds: strip the enclosing parentheses.
        var start = 0, end = u.count
        while start < end, u[start].isNotamSpace || u[start].isWhitespace { start += 1 }
        // FAA-style trailers ("CREATED: … SOURCE: …") after the NOTAM.
        if let cut = find("CREATED:", in: u, from: start, to: end) { end = cut }
        while end > start, u[end - 1].isWhitespace || u[end - 1].isNotamSpace { end -= 1 }
        if start < end, u[start] == "(" {
            start += 1
            if end > start, u[end - 1] == ")" {
                // The NOTAM ends with its closing parenthesis. Counting parentheses
                // instead would stop at numbered lists in item E ("1) TWY B CLSD").
                end -= 1
            } else {
                // Text after the NOTAM: the closer is the last ")" that is not an item marker's.
                let markerParens = Set(itemMarkers(in: u, from: start, to: end).map { $0.position + 1 })
                if let close = (start..<end).last(where: { u[$0] == ")" && !markerParens.contains($0) }) { end = close }
            }
        } else if end > start, u[end - 1] == ")" {
            let markerParens = Set(itemMarkers(in: u, from: start, to: end).map { $0.position + 1 })
            let opens = u[start..<end].filter { $0 == "(" }.count
            let closes = (start..<end).filter { u[$0] == ")" && !markerParens.contains($0) }.count
            if closes > opens && !markerParens.contains(end - 1) { end -= 1 }
        }
        while end > start, u[end - 1].isWhitespace || u[end - 1].isNotamSpace { end -= 1 }

        // Header.
        var identifier: NotamIdentifier?
        var kind = NotamKind.new
        var reference: NotamIdentifier?
        var itemsFrom = start
        let firstMarker = itemMarkers(in: u, from: start, to: end).first?.position ?? end
        var i = start
        while i < firstMarker {
            if let h = scanHeader(u, at: i) {
                identifier = h.identifier
                kind = h.kind
                var j = h.end
                while j < end, u[j].isWhitespace || u[j].isNotamSpace { j += 1 }
                if kind != .new, let (ref, refEnd) = NotamIdentifier.scan(u, at: j) {
                    reference = ref
                    j = refEnd
                }
                itemsFrom = j
                break
            }
            i += 1
        }
        if identifier == nil {
            // A bare identifier without NOTAMN/R/C still identifies the NOTAM.
            var k = start
            while k < firstMarker, u[k].isWhitespace || u[k].isNotamSpace { k += 1 }
            if let (id, idEnd) = NotamIdentifier.scan(u, at: k) { identifier = id; itemsFrom = idEnd }
            issues.append(NotamParseIssue(.missingHeader, "NOTAM header (number and NOTAMN/R/C) not found"))
        }
        if kind != .new && reference == nil {
            issues.append(NotamParseIssue(.invalidReference, "\(kind.rawValue) without the number of the NOTAM it refers to"))
        }

        // Items.
        let markers = acceptedMarkers(u, from: itemsFrom, to: end)
        guard identifier != nil || !markers.isEmpty else {
            return .failure(SegmentError(message: "No NOTAM header or items (Q, A–G) found"))
        }
        var items: [Character: String] = [:]
        for (k, m) in markers.enumerated() {
            let contentStart = m.position + 2
            let contentEnd = k + 1 < markers.count ? markers[k + 1].position : end
            items[m.letter] = contentEnd > contentStart ? String(u[contentStart..<contentEnd]) : ""
        }

        var notam = Notam(identifier: identifier, kind: kind, referencedIdentifier: reference, raw: raw)

        if let qText = items["Q"] {
            if let q = parseQLine(qText) {
                notam.qLine = q
                if q.fir == nil || q.code == nil || q.center == nil {
                    issues.append(NotamParseIssue(.incompleteQLine, "Q-line incomplete: \(NotamTextUtil.collapseSpaces(qText))"))
                }
            } else {
                issues.append(NotamParseIssue(.incompleteQLine, "Q-line not readable: \(NotamTextUtil.collapseSpaces(qText))"))
            }
        } else {
            issues.append(NotamParseIssue(.missingQLine, "No Q-line"))
        }

        if let a = items["A"] {
            notam.locations = parseLocations(a)
            if notam.locations.isEmpty { issues.append(NotamParseIssue(.missingLocation, "Item A has no location indicator")) }
        } else {
            issues.append(NotamParseIssue(.missingLocation, "No item A"))
        }

        if let b = items["B"] {
            if let d = parseDateTime(b) { notam.validFrom = d } else {
                issues.append(NotamParseIssue(.invalidStart, "Item B not a valid date-time: \(NotamTextUtil.collapseSpaces(b))"))
            }
        } else if kind != .cancel {
            issues.append(NotamParseIssue(.missingStart, "No item B (start of validity)"))
        }

        if let c = items["C"] {
            let cu = NotamTextUtil.collapseSpaces(c)
            if cu.contains("PERM") {
                notam.isPermanent = true
            } else if let d = parseDateTime(cu) {
                notam.validUntil = d
                notam.isEndEstimated = cu.contains("EST")
            } else if !cu.contains("UFN") {
                issues.append(NotamParseIssue(.invalidEnd, "Item C not a valid date-time: \(cu)"))
            }
        } else if kind != .cancel {
            issues.append(NotamParseIssue(.missingEnd, "No item C (end of validity)"))
        }
        if let b = notam.validFrom, let c = notam.validUntil, c < b {
            issues.append(NotamParseIssue(.endBeforeStart, "Item C is before item B"))
        }

        if let d = items["D"] {
            let s = NotamTextUtil.collapseSpaces(d)
            notam.schedule = s.isEmpty ? nil : s
        }
        if let e = items["E"] {
            notam.text = NotamTextUtil.normalizeLines(e)
        }
        if notam.text.isEmpty { issues.append(NotamParseIssue(.missingText, "No item E (NOTAM text)")) }
        if let f = items["F"] {
            let s = NotamTextUtil.collapseSpaces(f)
            notam.lowerLimitText = s.isEmpty ? nil : s
            if !s.isEmpty, NotamVerticalLimitParser.parse(s) == nil {
                issues.append(NotamParseIssue(.unrecognisedLimit, "Item F not recognised: \(s)"))
            }
        }
        if let g = items["G"] {
            let s = NotamTextUtil.collapseSpaces(g)
            notam.upperLimitText = s.isEmpty ? nil : s
            if !s.isEmpty, NotamVerticalLimitParser.parse(s) == nil {
                issues.append(NotamParseIssue(.unrecognisedLimit, "Item G not recognised: \(s)"))
            }
        }
        notam.parseIssues = issues
        return .success(notam)
    }

    // MARK: - Scanning helpers

    struct Header { var identifier: NotamIdentifier; var kind: NotamKind; var end: Int }
    struct Marker {
        var letter: Character
        var position: Int
        /// Glued to a preceding digit ("…1400E) RWY"), typically a line break lost in copying.
        var afterDigit = false
    }

    /// Original and uppercased characters with a 1:1 index mapping.
    static func characters(_ text: String) -> ([Character], [Character]) {
        let orig = Array(text)
        let upper = orig.map { ch -> Character in
            let s = String(ch).uppercased()
            return s.count == 1 ? Character(s) : ch
        }
        return (orig, upper)
    }

    /// `A1234/26 NOTAMN` starting exactly at `i`.
    static func scanHeader(_ u: [Character], at i: Int) -> Header? {
        guard let c = u[notamSafe: i], ("A"..."Z").contains(c) else { return nil }
        if i > 0, u[i - 1].isNotamAlphanumeric { return nil }
        guard let (id, idEnd) = NotamIdentifier.scan(u, at: i) else { return nil }
        var j = idEnd
        while let ch = u[notamSafe: j], ch.isWhitespace || ch.isNotamSpace { j += 1 }
        guard j + 5 <= u.count, String(u[j..<(j + 5)]) == "NOTAM" else { return nil }
        j += 5
        if u[notamSafe: j] == " " { j += 1 }
        guard let k = u[notamSafe: j], let kind = NotamKind(rawValue: "NOTAM\(k)") else { return nil }
        j += 1
        if let next = u[notamSafe: j], next.isNotamAlphanumeric { return nil }
        return Header(identifier: id, kind: kind, end: j)
    }

    /// Whether a header found at `i` starts a NOTAM rather than being quoted inside
    /// item E ("… REPLACES A0123/26 NOTAMN ISSUED …"): it must begin the text or a
    /// line (optionally after "("), or be followed — after the referenced number of
    /// a NOTAMR/NOTAMC — by an item marker.
    static func startsNotam(_ u: [Character], header h: Header, at i: Int) -> Bool {
        var k = i - 1
        while k >= 0, u[k] == " " || u[k] == "\t" { k -= 1 }
        if k < 0 || u[k] == "(" || u[k] == "\n" || u[k] == "\r" || u[k] == "\r\n" { return true }
        var j = h.end
        func skipSpaces() { while let ch = u[notamSafe: j], ch.isWhitespace || ch.isNotamSpace { j += 1 } }
        skipSpaces()
        if h.kind != .new, let (_, refEnd) = NotamIdentifier.scan(u, at: j) {
            j = refEnd
            skipSpaces()
        }
        guard let letter = u[notamSafe: j], u[notamSafe: j + 1] == ")" else { return false }
        return "QABCDEFG".contains(letter)
    }

    /// Item markers `Q)`, `A)` … `G)` that start a token.
    static func itemMarkers(in u: [Character], from: Int, to: Int) -> [Marker] {
        var out: [Marker] = []
        let letters: Set<Character> = ["Q", "A", "B", "C", "D", "E", "F", "G"]
        var p = max(0, from)
        while p + 1 < min(to, u.count) {
            if letters.contains(u[p]), u[p + 1] == ")" {
                let prev = p > 0 ? u[p - 1] : " "
                if p == from || prev.isWhitespace || prev.isNotamSpace || prev == "(" || prev == ")" {
                    out.append(Marker(letter: u[p], position: p))
                } else if prev.isNotamDigit {
                    out.append(Marker(letter: u[p], position: p, afterDigit: true))
                }
            }
            p += 1
        }
        return out
    }

    /// Markers in strict ICAO order (Q, A, B, C, D, E, F, G). Markers that appear
    /// out of order are treated as part of the preceding item's text, and F)/G)
    /// after E) must be followed by a short limit, so "(A)" or "TWY B)" inside
    /// item E never start a new item. Markers glued to a digit ("…1400E)") are
    /// accepted up to item E only.
    static func acceptedMarkers(_ u: [Character], from: Int, to: Int) -> [Marker] {
        let order: [Character: Int] = ["Q": 0, "A": 1, "B": 2, "C": 3, "D": 4, "E": 5, "F": 6, "G": 7]
        let all = itemMarkers(in: u, from: from, to: to)
        var accepted: [Marker] = []
        var last = -1
        for (k, m) in all.enumerated() {
            guard let o = order[m.letter], o > last, !(m.afterDigit && o >= 6) else { continue }
            if o >= 6, last >= 5 {
                // Content until the next later marker (or the end) must look like a limit.
                let nextPos = all[(k + 1)...].first { (order[$0.letter] ?? 0) > o }?.position ?? to
                let content = String(u[(m.position + 2)..<max(m.position + 2, nextPos)]).trimmingCharacters(in: .whitespacesAndNewlines)
                if content.count > 40 { continue }
            }
            accepted.append(m)
            last = o
        }
        return accepted
    }

    static func openingParenthesis(before i: Int, in u: [Character]) -> Int? {
        var k = i - 1
        while k >= 0, u[k] == " " || u[k] == "\t" { k -= 1 }
        return k >= 0 && u[k] == "(" ? k : nil
    }

    static func find(_ needle: String, in u: [Character], from: Int, to: Int) -> Int? {
        let n = Array(needle)
        guard !n.isEmpty, to - from >= n.count else { return nil }
        var k = from
        while k + n.count <= to {
            if Array(u[k..<(k + n.count)]) == n { return k }
            k += 1
        }
        return nil
    }

    static func parseLocations(_ text: String) -> [String] {
        let tokens = text.uppercased().split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "/" || $0 == ";" })
        var out: [String] = []
        for t in tokens {
            let s = String(t)
            // ICAO location indicators are four letters ("EBBU PART 2 OF 3" is not a list of locations).
            if s.count == 4, s.allSatisfy(\.isNotamLetter), s != "PART", !out.contains(s) {
                out.append(s)
            }
        }
        return out
    }

    /// Q-line slot assignment: 0 FIR, 1 code, 2 traffic, 3 purpose, 4 scope, 5 lower, 6 upper, 7 coordinate+radius.
    static func assign(_ tok: String, to slot: Int, in q: inout NotamQLine) -> Bool {
        switch slot {
        case 0:
            guard q.fir == nil, tok.count == 4, tok.allSatisfy(\.isNotamLetter) else { return false }
            q.fir = tok
        case 1:
            guard q.code == nil, tok.allSatisfy(\.isNotamLetter) else { return false }
            if tok.first == "Q", (3...5).contains(tok.count) {
                q.code = tok
            } else if tok.count == 4, q.fir != nil, NotamPurpose(letters: tok) == nil {
                q.code = "Q" + tok   // "EBBU/RTCA/…": code written without its leading Q
            } else {
                return false
            }
        case 2:
            guard q.traffic == nil, let t = NotamTraffic(code: tok) else { return false }
            q.traffic = t
        case 3:
            guard q.purpose.isEmpty, tok.count <= 5, let p = NotamPurpose(letters: tok) else { return false }
            q.purpose = p
        case 4:
            guard q.scope.isEmpty, tok.count <= 3, let s = NotamScope(letters: tok) else { return false }
            q.scope = s
        case 5:
            guard q.lowerFL == nil, (1...3).contains(tok.count), tok.allSatisfy(\.isNotamDigit), let v = Int(tok) else { return false }
            q.lowerFL = v
        case 6:
            guard q.upperFL == nil, (1...3).contains(tok.count), tok.allSatisfy(\.isNotamDigit), let v = Int(tok) else { return false }
            q.upperFL = v
        case 7:
            guard q.center == nil, let (c, r) = parseQCoordinate(tok) else { return false }
            q.center = c
            q.radiusNM = r
        default:
            return false
        }
        return true
    }

    /// `5054N00429E005` → (50°54'N 004°29'E, 5 NM). Seconds (`505405N0042904E`) are tolerated.
    static func parseQCoordinate(_ tok: String) -> (Coordinate, Double?)? {
        let chars = Array(tok)
        guard let ns = chars.firstIndex(where: { $0 == "N" || $0 == "S" }),
              let ew = chars[(ns + 1)...].firstIndex(where: { $0 == "E" || $0 == "W" }) else { return nil }
        let latPart = chars[..<ns], lonPart = chars[(ns + 1)..<ew]
        guard latPart.allSatisfy({ $0.isNotamDigit || $0 == "." }), lonPart.allSatisfy({ $0.isNotamDigit || $0 == "." }),
              latPart.count >= 4, lonPart.count >= 5 else { return nil }
        guard let c = CoordinateFormat.parse(String(chars[...ew])) else { return nil }
        let rest = chars[(ew + 1)...]
        if rest.isEmpty { return (c, nil) }
        guard rest.count <= 3, let r = NotamTextUtil.int(rest) else { return nil }
        return (c, Double(r))
    }
}
