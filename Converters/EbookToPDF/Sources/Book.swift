import ConverterCore
import Foundation

/// An unpacked EPUB: which files are its chapters, in which order, and its table of contents.
/// All file names are paths from the book's folder, such as "OEBPS/text/one.xhtml".
struct Book {
    let folder: URL
    private(set) var title = "", author = ""
    private(set) var chapters: [String] = []
    private(set) var contents: [(title: String, chapter: String)] = []

    init(_ folder: URL) throws {
        self.folder = folder
        // Shops lock books by encrypting the chapters. Fonts are often scrambled in books that anyone may read; that's fine.
        if let locks = Self.xml(folder.appendingPathComponent("META-INF/encryption.xml")) {
            let methods = Self.all("EncryptionMethod", in: locks).compactMap { $0.attribute(forName: "Algorithm")?.stringValue }
            if methods.contains(where: { !$0.contains("idpf.org") && !$0.contains("ns.adobe.com/pdf/enc") }) { throw ConversionError.lockedBook }
        }

        let container = Self.xml(folder.appendingPathComponent("META-INF/container.xml"))
        let packagePath = container.flatMap { Self.all("rootfile", in: $0).first?.attribute(forName: "full-path")?.stringValue } ?? "content.opf"
        guard let packageFile = Self.inside(folder, packagePath), let package = Self.xml(packageFile) else { throw ConversionError.damaged }
        title = Self.all("title", in: package).first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        author = Self.all("creator", in: package).first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        var items: [String: (path: String, type: String, properties: String)] = [:]
        for item in Self.all("item", in: package) {
            guard let id = item.attribute(forName: "id")?.stringValue, let link = item.attribute(forName: "href")?.stringValue else { continue }
            items[id] = (Self.resolve(link, from: packagePath), item.attribute(forName: "media-type")?.stringValue ?? "", item.attribute(forName: "properties")?.stringValue ?? "")
        }
        let spine = Self.all("spine", in: package).first
        for reference in Self.all("itemref", in: package) {
            guard let id = reference.attribute(forName: "idref")?.stringValue, let item = items[id], !chapters.contains(item.path) else { continue }
            // The table of contents is a page for reading apps; the sidebar has it.
            if item.properties.split(separator: " ").contains("nav"), reference.attribute(forName: "linear")?.stringValue == "no" { continue }
            if Self.inside(folder, item.path) != nil { chapters.append(item.path) }
        }
        guard !chapters.isEmpty else { throw items.isEmpty ? ConversionError.damaged : ConversionError.emptyBook }

        if let nav = items.values.first(where: { $0.properties.split(separator: " ").contains("nav") }), let file = Self.inside(folder, nav.path), let page = Self.xml(file) {
            let lists = Self.all("nav", in: page)
            let list = lists.first { ($0.attribute(forName: "epub:type") ?? $0.attribute(forName: "type"))?.stringValue == "toc" } ?? lists.first
            contents = (list.map { Self.all("a", in: $0) } ?? []).compactMap { link in
                link.attribute(forName: "href")?.stringValue.map { (Self.oneLine(link.stringValue), Self.resolve($0, from: nav.path)) }
            }
        }
        if contents.isEmpty, let ncx = spine?.attribute(forName: "toc")?.stringValue.flatMap({ items[$0] }) ?? items.values.first(where: { $0.type.contains("ncx") }),
           let file = Self.inside(folder, ncx.path), let page = Self.xml(file) {
            contents = Self.all("navPoint", in: page).compactMap { point in
                guard let link = point.elements(forName: "content").first?.attribute(forName: "src")?.stringValue else { return nil }
                return (Self.oneLine(point.elements(forName: "navLabel").first?.stringValue), Self.resolve(link, from: ncx.path))
            }
        }
    }

    /// The chapter as a page for the web engine, or nil if it can't be read.
    func html(_ chapter: String) -> String? {
        guard let file = Self.inside(folder, chapter), let data = try? Data(contentsOf: file), !data.isEmpty else { return nil }
        if ["jpg", "jpeg", "png", "gif", "svg", "webp"].contains(file.pathExtension.lowercased()) {
            return "<!DOCTYPE html><html><head>\(Self.head(chapter))</head><body><img src=\"/\(Self.escape(chapter))\"></body></html>"
        }
        let text: String
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { text = String(data: data, encoding: .utf16) ?? "" }
        else { text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self) }
        return Self.page(text, chapter)
    }

    /// Books are written in XML, where `<a id="x"/>` is complete. In a web page it would stay open and swallow what follows.
    static func page(_ text: String, _ chapter: String) -> String {
        var html = text.replacingOccurrences(of: #"^\s*(\x{FEFF})?<\?xml[^>]*\?>"#, with: "", options: .regularExpression)
        html = html.replacingOccurrences(of: #"<(a|abbr|b|big|blockquote|body|caption|center|cite|code|dd|del|dfn|div|dl|dt|em|figcaption|figure|font|footer|h[1-6]|header|i|iframe|ins|kbd|li|nav|ol|p|pre|q|s|samp|script|section|small|span|strike|strong|style|sub|sup|table|tbody|td|tfoot|th|thead|title|tr|tt|u|ul|var|video|audio)((?:\s+[\w:.-]+\s*=\s*(?:"[^"]*"|'[^']*'))*)\s*/>"#,
                                          with: "<$1$2></$1>", options: [.regularExpression, .caseInsensitive])
        html = html.replacingOccurrences(of: #"<base\b[^>]*>|<meta\b[^>]*>"#, with: "", options: [.regularExpression, .caseInsensitive])
        if let start = html.range(of: #"<head\b[^>]*>"#, options: [.regularExpression, .caseInsensitive]) {
            html.insert(contentsOf: head(chapter), at: start.upperBound)
            return html
        }
        return "<!DOCTYPE html><html><head>\(head(chapter))</head>\(html)</html>"
    }

    /// Links and pictures count from the chapter's own folder. The book's own style comes later, so it wins.
    private static func head(_ chapter: String) -> String {
        let folder = (chapter as NSString).deletingLastPathComponent
        let path = folder.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? folder
        return """
            <meta charset="utf-8"><base href="/\(escape(path))\(folder.isEmpty ? "" : "/")"><style>
            html { font: 11.5pt/1.5 Georgia, "Times New Roman", serif; color: #111; overflow-wrap: break-word; }
            body { margin: 0; } img, svg, video { max-width: 100% !important; max-height: 720pt !important; }
            h1, h2, h3, h4 { line-height: 1.25; break-after: avoid; } figure { margin: 1em 0; break-inside: avoid; }
            pre { white-space: pre-wrap; } a { color: inherit; }
            </style>
            """
    }

    // MARK: Files

    /// A file in the book's folder, or nil if it isn't there or lies outside.
    private static func inside(_ folder: URL, _ path: String) -> URL? {
        let file = folder.appendingPathComponent(path).standardizedFileURL
        guard file.path.hasPrefix(folder.standardizedFileURL.path + "/"), FileManager.default.isReadableFile(atPath: file.path) else { return nil }
        return file
    }

    /// "../text/one.xhtml#part2" from "OEBPS/nav/toc.xhtml" is "OEBPS/text/one.xhtml".
    static func resolve(_ link: String, from file: String) -> String {
        let path = link.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        if path.isEmpty { return file }
        var parts = file.split(separator: "/").dropLast().map(String.init)
        for part in (path.removingPercentEncoding ?? path).split(separator: "/") {
            if part == ".." { _ = parts.popLast() } else if part != "." { parts.append(String(part)) }
        }
        return parts.joined(separator: "/")
    }

    // MARK: XML

    private static func xml(_ file: URL) -> XMLElement? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        // Never follows references to other files. Tidying helps with books that aren't quite correct.
        let strict = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
        return (strict ?? (try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever, .documentTidyXML])))?.rootElement()
    }

    private static func all(_ name: String, in element: XMLElement) -> [XMLElement] {
        var found: [XMLElement] = [], waiting = [element]
        while let next = waiting.popLast() {
            if next.localName == name { found.append(next) }
            waiting += (next.children ?? []).reversed().compactMap { $0 as? XMLElement }
        }
        return found
    }

    private static func oneLine(_ text: String?) -> String { (text ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    private static func escape(_ text: String) -> String { text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;") }
}
