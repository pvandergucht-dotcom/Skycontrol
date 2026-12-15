import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// A minimal, lenient XML element tree used by the GPX, KML and Garmin FPL readers.
/// Element and attribute names are stored without namespace prefix; lookups are
/// case-insensitive so hand-edited files still load.
struct FormatXMLElement: Sendable {
    /// Local name as written (prefix removed).
    var name: String
    /// Lower-cased local name, for matching.
    var key: String
    /// Attributes by lower-cased local name.
    var attributes: [String: String]
    var children: [FormatXMLElement]
    var text: String
    /// 1-based line of the start tag.
    var line: Int

    init(name: String, attributes: [String: String], line: Int) {
        let local = FormatXMLElement.localName(name)
        self.name = local
        self.key = local.lowercased()
        var attrs: [String: String] = [:]
        for (k, v) in attributes where !k.hasPrefix("xmlns") {
            attrs[FormatXMLElement.localName(k).lowercased()] = v
        }
        self.attributes = attrs
        self.children = []
        self.text = ""
        self.line = line
    }

    static func localName(_ qualified: String) -> String {
        if let idx = qualified.lastIndex(of: ":") { return String(qualified[qualified.index(after: idx)...]) }
        return qualified
    }

    func child(_ name: String) -> FormatXMLElement? {
        let k = name.lowercased()
        return children.first { $0.key == k }
    }

    func children(_ name: String) -> [FormatXMLElement] {
        let k = name.lowercased()
        return children.filter { $0.key == k }
    }

    /// All descendants (depth-first, document order) with the given name, not descending into matches.
    func descendants(_ name: String) -> [FormatXMLElement] {
        let k = name.lowercased()
        var out: [FormatXMLElement] = []
        func walk(_ e: FormatXMLElement) {
            for c in e.children {
                if c.key == k { out.append(c) } else { walk(c) }
            }
        }
        walk(self)
        return out
    }

    /// First descendant with the given name.
    func firstDescendant(_ name: String) -> FormatXMLElement? {
        let k = name.lowercased()
        for c in children {
            if c.key == k { return c }
            if let d = c.firstDescendant(name) { return d }
        }
        return nil
    }

    var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Trimmed text of the first child called `name`, nil when missing or empty.
    func childText(_ name: String) -> String? {
        FormatText.nonEmpty(child(name)?.text)
    }

    func attribute(_ name: String) -> String? { attributes[name.lowercased()] }
}

/// Outcome of reading an XML document: the (possibly partial) tree and the first parse error.
struct FormatXMLDocument: Sendable {
    var root: FormatXMLElement?
    var errorLine: Int?
    var errorMessage: String?
}

enum FormatXMLReader {
    /// Parses `data`. On malformed input the elements read so far are kept and
    /// the error is reported; external entities are never resolved.
    static func parse(_ data: Data) -> FormatXMLDocument {
        let builder = FormatXMLTreeBuilder()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false
        parser.delegate = builder
        let ok = parser.parse()
        var doc = FormatXMLDocument(root: builder.finish())
        if !ok || builder.errorMessage != nil {
            doc.errorLine = builder.errorLine ?? (parser.lineNumber > 0 ? parser.lineNumber : nil)
            doc.errorMessage = builder.errorMessage ?? parser.parserError.map { "XML error: \($0.localizedDescription)" }
                ?? "Malformed XML"
        }
        return doc
    }
}

/// XMLParser delegate that builds a `FormatXMLElement` tree. Used synchronously on one thread.
final class FormatXMLTreeBuilder: NSObject, XMLParserDelegate {
    var stack: [FormatXMLElement] = []
    var roots: [FormatXMLElement] = []
    var errorLine: Int?
    var errorMessage: String?

    func finish() -> FormatXMLElement? {
        // Fold any unclosed elements (truncated file) into their parents so partial data survives.
        while stack.count > 1 {
            let last = stack.removeLast()
            stack[stack.count - 1].children.append(last)
        }
        if let open = stack.popLast() { roots.append(open) }
        return roots.first
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        stack.append(FormatXMLElement(name: elementName, attributes: attributeDict, line: parser.lineNumber))
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard let done = stack.popLast() else { return }
        if stack.isEmpty { roots.append(done) } else { stack[stack.count - 1].children.append(done) }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard !stack.isEmpty else { return }
        stack[stack.count - 1].text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard !stack.isEmpty else { return }
        stack[stack.count - 1].text += String(decoding: CDATABlock, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        if errorMessage == nil {
            errorLine = parser.lineNumber > 0 ? parser.lineNumber : nil
            errorMessage = "Malformed XML (\(parseError.localizedDescription))"
        }
    }
}

/// Builds indented XML text with correct escaping.
struct FormatXMLWriter {
    private(set) var output: String
    private var stack: [String] = []
    private let indentUnit = "  "

    init(declaration: Bool = true) {
        output = declaration ? "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" : ""
    }

    private var indent: String { String(repeating: indentUnit, count: stack.count) }

    mutating func open(_ name: String, _ attributes: [(String, String)] = []) {
        output += indent + "<" + name + Self.attributeString(attributes) + ">\n"
        stack.append(name)
    }

    mutating func close() {
        guard let name = stack.popLast() else { return }
        output += indent + "</" + name + ">\n"
    }

    mutating func closeAll() { while !stack.isEmpty { close() } }

    mutating func leaf(_ name: String, _ text: String, _ attributes: [(String, String)] = []) {
        output += indent + "<" + name + Self.attributeString(attributes) + ">" + Self.escape(text) + "</" + name + ">\n"
    }

    mutating func leaf(_ name: String, ifPresent text: String?) {
        if let t = text, !t.isEmpty { leaf(name, t) }
    }

    mutating func empty(_ name: String, _ attributes: [(String, String)] = []) {
        output += indent + "<" + name + Self.attributeString(attributes) + "/>\n"
    }

    /// `<name><![CDATA[text]]></name>` — only used for descriptions that may contain markup.
    mutating func cdataLeaf(_ name: String, _ text: String) {
        let safe = Self.stripInvalidCharacters(text).replacingOccurrences(of: "]]>", with: "]]]]><![CDATA[>")
        output += indent + "<" + name + "><![CDATA[" + safe + "]]></" + name + ">\n"
    }

    static func attributeString(_ attributes: [(String, String)]) -> String {
        attributes.map { " \($0.0)=\"\(escape($0.1, attribute: true))\"" }.joined()
    }

    /// Escapes XML special characters and removes characters that are illegal in XML 1.0.
    static func escape(_ text: String, attribute: Bool = false) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for scalar in stripInvalidCharacters(text).unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"" where attribute: out += "&quot;"
            case "'" where attribute: out += "&apos;"
            case "\n" where attribute: out += "&#10;"
            case "\r": out += "&#13;"
            case "\t" where attribute: out += "&#9;"
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    static func stripInvalidCharacters(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for s in text.unicodeScalars {
            let v = s.value
            let valid = v == 0x9 || v == 0xA || v == 0xD || (0x20...0xD7FF).contains(v)
                || (0xE000...0xFFFD).contains(v) || (0x10000...0x10FFFF).contains(v)
            if valid { out.append(s) }
        }
        return String(out)
    }
}
