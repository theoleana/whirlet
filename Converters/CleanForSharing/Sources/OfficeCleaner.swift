import ConverterCore
import Foundation

/// Word, Excel and PowerPoint files are ZIP archives of XML. Parts that only hold hidden details are taken out,
/// a few others are edited, and the rest is copied byte for byte.
enum OfficeCleaner {
    static func clean(_ original: Data, job: Job, depth: Int = 0) throws -> Cleaned {
        // Office wraps files that have a password in its older container.
        if original.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) { throw ConversionError.passwordProtected }
        var office = OfficeFile(archive: try Archive(original), job: job, depth: depth)
        try office.clean()
        if office.result.removed.isEmpty { office.result.data = original } else {
            office.result.data = try office.archive.data()
            guard try Archive(office.result.data).names == office.archive.names else { throw ConversionError.damaged }
        }
        return office.result
    }
}

private struct OfficeFile {
    var archive: Archive
    let job: Job
    let depth: Int
    var result = Cleaned()
    private var people = AuthorNames()
    private var gone: Set<String> = []
    private var visible: [String] = []  // Text of the parts people read, to look for removed names in.
    private var comments = 0, changes = 0, notes = 0, hiddenSlides = 0, hiddenSheets = 0, cropped = 0, embedded = 0, fileLinks = 0, unchecked = 0
    private var hasHiddenText = false, hasHiddenCells = false, hasOutsideData = false, hasPivotData = false

    init(archive: Archive, job: Job, depth: Int) { (self.archive, self.job, self.depth) = (archive, job, depth) }

    mutating func clean() throws {
        guard archive.contains("[Content_Types].xml") else { throw ConversionError.damaged }
        if archive.names.contains(where: { $0.hasPrefix("_xmlsignatures/") }) { throw ConversionError.signed }
        try readProperties()
        try chooseParts()
        for (index, name) in archive.names.enumerated() where !gone.contains(name) && !name.hasSuffix("/") {
            if job.isCancelled { throw ConversionError.cancelled }
            if depth == 0 { job.report(Double(index) / Double(archive.names.count), "Looking for hidden details") }
            try autoreleasepool { try cleanPart(name) }
        }
        try unlink()
        archive.remove(gone)

        result.left += counted(comments, "comment", "comments")
        if changes > 0 { result.left.append("tracked changes, with the old wording") }
        if hasHiddenText { result.left.append("hidden text") }
        result.left += counted(notes, "slide with speaker notes", "slides with speaker notes") + counted(hiddenSlides, "hidden slide", "hidden slides")
        result.left += counted(hiddenSheets, "hidden sheet", "hidden sheets")
        if hasHiddenCells { result.left.append("hidden rows or columns") }
        if hasPivotData { result.left.append("a pivot table's full data") }
        if hasOutsideData { result.left.append("connections to other data") }
        result.left += counted(cropped, "cropped picture, with the parts cut off", "cropped pictures, with the parts cut off")
        result.left += counted(embedded, "embedded file", "embedded files") + counted(fileLinks, "link to a file on a computer", "links to files on a computer")
        result.left += counted(unchecked, "picture I couldn't check", "pictures I couldn't check")
        if visible.contains(where: { result.showsName(in: $0) }) { result.left.append("a removed name in the text") }
    }

    // MARK: Parts that go

    /// "Properties" in Office: who wrote it, for which company, when, for how long.
    private mutating func readProperties() throws {
        for name in archive.names where name.hasPrefix("docProps/") {
            gone.insert(name)
            guard name.hasSuffix(".xml") else { result.removed.insert(.preview); continue }
            let xml = try Markup(try archive.read(name))
            for element in xml.elements.dropFirst() {
                let text = xml.text(element)
                guard !text.isEmpty else { continue }
                switch element.name {
                case "creator", "lastModifiedBy", "Manager": result.removed.insert(.names); result.remember(text)
                case "Company": result.removed.insert(.company); result.remember(text)
                case "created", "modified", "lastPrinted": result.removed.insert(.dates)
                case "title", "subject", "keywords", "description", "category", "contentStatus": result.removed.insert(.titles)
                case "revision", "TotalTime", "version": result.removed.insert(.history)
                case "HyperlinkBase": result.removed.insert(.folders)
                default: result.removed.insert(name == "docProps/custom.xml" ? .other : .app)
                }
            }
            if result.removed.isEmpty { result.removed.insert(.app) }
        }
    }

    private mutating func chooseParts() throws {
        for name in archive.names {
            if name.hasPrefix("docMetadata/") { gone.insert(name); result.removed.insert(.other) }
            // Edit histories of shared workbooks and of presentations, with names, email addresses and old text.
            if name.hasPrefix("xl/revisions/") || name.hasPrefix("ppt/changesInfos/") || name == "ppt/revisionInfo.xml" { gone.insert(name); result.removed.insert(.history) }
            // The name of the printer, often with that of an office or a person.
            if name.contains("/printerSettings/") { gone.insert(name); result.removed.insert(.app) }
        }
        // Data from company systems, kept beside the document. In Excel it can also be the queries that a sheet needs.
        let extra = archive.names.filter { $0.hasPrefix("customXml/") }
        let holdsQueries = try archive.contains("xl/workbook.xml") && extra.contains { name in
            let data = try archive.read(name)
            return data.range(of: Data("DataMashup".utf8)) != nil || data.range(of: "DataMashup".data(using: .utf16LittleEndian)!) != nil
        }
        if holdsQueries { hasOutsideData = true } else if !extra.isEmpty { gone.formUnion(extra); result.removed.insert(.other) }
        if archive.contains("xl/connections.xml") || archive.names.contains(where: { $0.hasPrefix("xl/externalLinks/") }) { hasOutsideData = true }
        hasPivotData = archive.names.contains { $0.hasPrefix("xl/pivotCache/pivotCacheRecords") }
        for name in Array(gone) {
            let path = name as NSString, links = path.deletingLastPathComponent + "/_rels/" + path.lastPathComponent + ".rels"
            if archive.contains(links) { gone.insert(links) }
        }
    }

    /// Takes the links to those parts out as well.
    private mutating func unlink() throws {
        for name in archive.names where name.hasSuffix(".rels") && !gone.contains(name) {
            let folder = ((name as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
            var xml = try Markup(try archive.read(name))
            for link in xml.elements where link.name == "Relationship" {
                let target = xml[link, "Target"] ?? "", type = xml[link, "Type"] ?? ""
                if ["/attachedTemplate", "/mailMergeSource", "/mailMergeHeaderSource", "/recipientData"].contains(where: type.hasSuffix) {
                    xml.remove(link)
                    result.removed.insert(.folders)
                    if xml[link, "TargetMode"] != "External" { gone.insert(Self.resolved(target, from: folder)) }
                } else if xml[link, "TargetMode"] == "External" {
                    if withoutFolders(target.removingPercentEncoding ?? target) != nil { fileLinks += 1 }
                } else if gone.contains(Self.resolved(target.removingPercentEncoding ?? target, from: folder)) { xml.remove(link) }
            }
            if xml.isEdited { try archive.replace(name, with: xml.data()) }
        }
        guard !gone.isEmpty else { return }
        var types = try Markup(try archive.read("[Content_Types].xml"))
        for part in types.elements where part.name == "Override" && gone.contains(String((types[part, "PartName"] ?? "").dropFirst())) { types.remove(part) }
        if types.isEdited { try archive.replace("[Content_Types].xml", with: types.data()) }
    }

    private static func resolved(_ path: String, from folder: String) -> String {
        if path.hasPrefix("/") { return String(path.dropFirst()) }
        var parts = folder.split(separator: "/").map(String.init)
        for part in path.split(separator: "/") {
            if part == ".." { _ = parts.popLast() } else if part != "." { parts.append(String(part)) }
        }
        return parts.joined(separator: "/")
    }

    // MARK: Parts that stay

    private mutating func cleanPart(_ name: String) throws {
        let type = (name as NSString).pathExtension.lowercased()
        if name.contains("/media/") { return try cleanPicture(name, type) }
        if name.contains("/embeddings/") {
            embedded += 1
            // The numbers behind a chart are a whole workbook, with its own author.
            guard CleanForSharing.office.contains(type), depth < 3 else { return }
            let inside = try OfficeCleaner.clean(try archive.read(name), job: job, depth: depth + 1)
            if !inside.removed.isEmpty { try archive.replace(name, with: inside.data) }
            result.removed.formUnion(inside.removed)
            result.names.formUnion(inside.names)
            return
        }
        guard type == "xml", let area = name.split(separator: "/").first.map(String.init), ["word", "xl", "ppt"].contains(area),
              !name.contains("/theme/"), !name.hasPrefix("xl/pivotCache/pivotCacheRecords"), name != "xl/calcChain.xml", name != "xl/styles.xml" else { return }
        if name.hasPrefix("xl/worksheets/") || name == "xl/sharedStrings.xml" { return try cleanCells(name) }
        var xml = try Markup(try archive.read(name))
        if area == "word" { cleanWord(&xml, name) } else if area == "ppt" { cleanSlides(&xml, name) } else { cleanWorkbook(&xml, name) }
        cleanCommon(&xml)
        if xml.isEdited { try archive.replace(name, with: xml.data()) }
    }

    private mutating func cleanPicture(_ name: String, _ type: String) throws {
        guard CleanForSharing.pictures.contains(type) else {
            if ["emf", "wmf", "svg", "bmp", "wdp"].contains(type) { return }  // These hold drawings, not camera details.
            embedded += 1  // Sound and video.
            return
        }
        guard let picture = try? PictureCleaner.clean(try archive.read(name)) else { unchecked += 1; return }
        guard !picture.removed.isEmpty else { return }
        try archive.replace(name, with: picture.data)
        result.removed.formUnion(picture.removed)
        result.names.formUnion(picture.names)
    }

    /// Sheets can be huge, so they are only taken apart if something has to change.
    private mutating func cleanCells(_ name: String) throws {
        let data = try archive.read(name)
        if name == "xl/sharedStrings.xml" { visible.append(String(decoding: data, as: UTF8.self)); return }
        if data.range(of: Data(" hidden=\"1\"".utf8)) != nil || data.range(of: Data(" hidden=\"true\"".utf8)) != nil { hasHiddenCells = true }
        guard gone.contains(where: { $0.contains("/printerSettings/") }), data.range(of: Data("pageSetup".utf8)) != nil else { return }
        var xml = try Markup(data)
        for setup in xml.elements where setup.name == "pageSetup" { setup.attributes.filter { $0.name == "id" }.forEach { xml.remove($0) } }
        if xml.isEdited { try archive.replace(name, with: xml.data()) }
    }

    private static let fixedDate = "2000-01-01T00:00:00.000"

    /// Names on comments and changes, and folders in the descriptions of pictures. All three programs write these alike.
    private mutating func cleanCommon(_ xml: inout Markup) {
        for element in xml.elements {
            if element.name == "AlternateContent", element.contentEnd - element.contentStart < 5000, xml.text(element).contains("absPath") {
                xml.remove(element)  // Where the workbook was last saved.
                result.removed.insert(.folders)
            }
            if element.name == "absPath" { xml.remove(element); result.removed.insert(.folders) }
            if element.name == "srcRect", element.attributes.contains(where: { (Double(xml.value($0).replacingOccurrences(of: "%", with: "")) ?? 0) > 0 }) { cropped += 1 }
            var standIn: (name: String, initials: String)?
            let isPerson = ["person", "cmAuthor", "author"].contains(element.name)
            for attribute in element.attributes {
                switch attribute.name {
                case "author", "displayName", "userName": break
                case "name" where isPerson: break
                case "descr", "title", "name":
                    if let short = withoutFolders(xml.value(attribute)) { xml.set(attribute, short); result.removed.insert(.folders) }
                    continue
                default: continue
                }
                let name = xml.value(attribute)
                guard let new = people.standIn(for: name) else { continue }
                xml.set(attribute, new.name)
                result.removed.insert(.names)
                result.remember(name)
                standIn = new
            }
            guard let standIn else { continue }
            for attribute in element.attributes {
                switch attribute.name {
                case "initials": xml.set(attribute, standIn.initials)
                case "userId": xml.set(attribute, standIn.name)
                case "providerId", "userProvider": xml.set(attribute, "None")
                default: break
                }
            }
        }
        // Times that the format insists on become one fixed time, others go.
        for element in xml.elements {
            for attribute in element.attributes where ["created", "dT", "dateUtc", "dt"].contains(attribute.name) && ["comment", "cm", "reply", "threadedComment", "reactionInfo", "commentExtensible"].contains(element.name) {
                if attribute.name == "dt" || element.name == "commentExtensible" { xml.remove(attribute) } else if xml.value(attribute) != Self.fixedDate { xml.set(attribute, Self.fixedDate) } else { continue }
                result.removed.insert(.dates)
            }
        }
    }

    // MARK: Word

    private static let settings: [String: Detail] = ["rsids": .history, "docId": .history, "attachedTemplate": .folders, "mailMerge": .folders, "docVars": .other]
    /// Fields that repeat what was just removed. Locked, they go on showing what they show now.
    private static let fields: Set<String> = ["AUTHOR", "LASTSAVEDBY", "TITLE", "SUBJECT", "KEYWORDS", "COMMENTS", "INFO", "DOCPROPERTY", "DOCVARIABLE", "CREATEDATE", "SAVEDATE", "PRINTDATE",
                                              "EDITTIME", "REVNUM", "TEMPLATE", "CITATION", "BIBLIOGRAPHY", "MERGEFIELD", "FILENAME"]

    private mutating func cleanWord(_ xml: inout Markup, _ name: String) {
        let isComments = name.hasSuffix("/comments.xml"), root = xml.elements[0].name
        if isComments { comments += xml.elements.filter { $0.name == "comment" }.count }
        var open: [(start: Markup.Element, code: String)] = [], hiddenRuns: Set<Int> = [], words = ""
        for element in xml.elements {
            for attribute in element.attributes where attribute.name.hasPrefix("rsid") && root != "settings" { xml.remove(attribute); result.removed.insert(.history) }
            if root == "settings", let detail = Self.settings[element.name] { xml.remove(element); result.removed.insert(detail) }
            if element.name == "presenceInfo" { xml.remove(element); result.removed.insert(.names) }
            if element.attributes.contains(where: { $0.name == "author" }) {
                if !isComments, root != "people" { changes += 1 }
                for date in element.attributes where date.name == "date" { xml.remove(date); result.removed.insert(.dates) }
            }
            switch element.name {
            // Without this, Word would fill in the emptied details over the text on the page.
            case "dataBinding": xml.remove(element)
            case "printerSettings": xml.remove(element)
            case "fldSimple": lock(element, xml[element, "instr"] ?? "", &xml)
            case "fldChar":
                switch xml[element, "fldCharType"] {
                case "begin": open.append((element, ""))
                case "end": if let field = open.popLast() { lock(field.start, field.code, &xml) }
                default: break
                }
            case "instrText": if !open.isEmpty { open[open.count - 1].code += xml.text(element) }
            case "vanish" where !["0", "false", "off"].contains(xml[element, "val"] ?? "1"):
                if let format = element.parent, let run = xml.elements[format].parent, xml.elements[run].name == "r" { hiddenRuns.insert(run) }
            case "t":
                let text = xml.text(element)
                words += text
                if let run = element.parent, hiddenRuns.contains(run), !text.allSatisfy(\.isWhitespace) { hasHiddenText = true }
            case "p": words += "\n"
            default: break
            }
        }
        visible.append(words)
    }

    private func lock(_ field: Markup.Element, _ code: String, _ xml: inout Markup) {
        guard let kind = code.split(whereSeparator: \.isWhitespace).first, Self.fields.contains(kind.uppercased()) else { return }
        if let old = field.attributes.first(where: { $0.name == "fldLock" }) { xml.set(old, "1") } else { xml.add(xml.prefix(field) + "fldLock", "1", to: field) }
    }

    // MARK: PowerPoint

    private mutating func cleanSlides(_ xml: inout Markup, _ name: String) {
        let texts = xml.elements.filter { element in element.name == "t" && element.parent.map { xml.elements[$0].name != "fld" } ?? true }.map(xml.text)
        if name.hasPrefix("ppt/notesSlides/"), texts.contains(where: { !$0.allSatisfy(\.isWhitespace) }) { notes += 1 }
        if name.hasPrefix("ppt/slides/"), ["0", "false"].contains(xml[xml.elements[0], "show"] ?? "1") { hiddenSlides += 1 }
        if name.hasPrefix("ppt/comments/") { comments += xml.elements.filter { $0.name == "cm" || $0.name == "reply" }.count }
        visible.append(texts.joined(separator: "\n"))
    }

    // MARK: Excel

    private mutating func cleanWorkbook(_ xml: inout Markup, _ name: String) {
        if name == "xl/workbook.xml" { hiddenSheets += xml.elements.filter { $0.name == "sheet" && ["hidden", "veryHidden"].contains(xml[$0, "state"] ?? "") }.count }
        for element in xml.elements where ["fileSharing", "pivotCacheDefinition", "pageSetup"].contains(element.name) {
            for attribute in element.attributes {
                switch attribute.name {
                case "userName" where element.name == "fileSharing", "refreshedBy":
                    result.remember(xml.value(attribute))
                    result.removed.insert(.names)
                    xml.remove(attribute)
                case "refreshedDate", "refreshedDateIso": xml.remove(attribute); result.removed.insert(.dates)
                case "id" where element.name == "pageSetup": xml.remove(attribute)
                default: break
                }
            }
        }
        guard xml.elements[0].name == "comments" else { return }
        comments += xml.elements.filter { $0.name == "comment" }.count
        for element in xml.elements where element.name == "author" {
            let name = xml.text(element)
            // "tc=…" isn't a name but ties the comment to its thread.
            guard !name.hasPrefix("tc="), let new = people.standIn(for: name) else { continue }
            xml.setText(element, new.name)
            result.removed.insert(.names)
            result.remember(name)
        }
        // Excel starts each comment with its writer's name.
        for element in xml.elements where element.name == "t" {
            let text = xml.text(element), start = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if start.hasSuffix(":"), let new = people.known(String(start.dropLast())) { xml.setText(element, new + ":") } else { visible.append(text) }
        }
    }
}
