import ConverterCore
import Foundation
import PDFKit
import PDFSupport

public let converters: [any Converter] = [PDFPassword()]

/// Adds a password to a PDF, or saves a copy without one if you type the right password.
struct PDFPassword: FileConverter {
    let info = ConverterInfo(
        id: "pdf-password",
        option: WheelOption(id: "password", title: "Password", symbol: "lock", order: 240,
                            failureTitle: "Couldn't change the password of {files}", group: .privacy),
        accepts: ["pdf"], produces: ["pdf"])

    func input(for files: [URL]) throws -> InputRequest? {
        let readable = files.compactMap { file in PDFDocument(url: file).map { (file, $0.isLocked) } }
        let locked = readable.filter(\.1).map(\.0)
        if readable.isEmpty { return nil }  // `convert` says what is wrong with them.
        if locked.isEmpty {
            return .password(title: "Add a password", hint: "Anyone opening the PDF will need it. It can't be recovered if you forget it.",
                             confirm: true, button: "Add Password") { Self.problem(with: $0.reveal()) }
        }
        guard locked.count == readable.count else { throw ConversionError.mixed }
        return .password(title: "Remove the password", hint: "Type the current password. The original stays locked.", button: "Remove Password") { password in
            let opened = locked.filter { PDFDocument(url: $0)?.unlock(withPassword: password.reveal()) == true }.count
            if opened == locked.count { return nil }
            return opened == 0 ? "That password isn't right." : "That password opens only \(opened) of the \(locked.count) PDFs."
        }
    }

    /// macOS can only write passwords of up to 32 plain characters. With others it saves the PDF *without* protection
    /// and reports success, so they have to be turned away here.
    static func problem(with password: String) -> String? {
        guard password.unicodeScalars.allSatisfy({ (0x20...0x7E).contains($0.value) }) else {
            return "Use only plain letters, numbers and symbols, without accents or emoji."
        }
        return password.utf8.count > 32 ? "Use at most 32 characters." : nil
    }

    func convert(_ file: URL, job: Job) throws -> Output {
        let folder = file.deletingLastPathComponent()
        let document: PDFDocument, wasLocked: Bool
        do { (document, wasLocked) = (try PDFSupport.open(file), false) } catch let error as ConversionError where error == .passwordProtected {
            guard let locked = PDFDocument(url: file) else { throw ConversionError.damaged }
            (document, wasLocked) = (locked, true)
        }
        let password = try job.password().reveal()

        if wasLocked {
            guard document.unlock(withPassword: password) else { throw ConversionError.wrongPassword }
            let data = try Self.unprotected(document)
            return Output(url: try job.save(data, in: folder, name: "\(file.baseName) unlocked", type: "pdf"), note: "This copy opens without a password")
        }
        // Opens freely, but its author limited what may be done with it.
        guard !document.isEncrypted else { throw ConversionError.restricted }
        if Self.problem(with: password) != nil { throw ConversionError.unusablePassword }
        let data = try Self.protected(document, with: password)
        return Output(url: try job.save(data, in: folder, name: "\(file.baseName) protected", type: "pdf"), note: "The original is still without a password")
    }

    private static func protected(_ document: PDFDocument, with password: String) throws -> Data {
        let options: [PDFDocumentWriteOption: Any] = [.userPasswordOption: password, .ownerPasswordOption: password]
        // Never trust the result unseen: it must refuse to open without the password, and open with it.
        guard let data = document.dataRepresentation(options: options), let check = PDFDocument(data: data),
              check.isLocked, !check.unlock(withPassword: "x" + password), check.unlock(withPassword: password), check.pageCount == document.pageCount
        else { throw ConversionError.notProtected }
        return data
    }

    /// PDFKit keeps the protection when it saves the document itself, so the pages move into a new one.
    private static func unprotected(_ document: PDFDocument) throws -> Data {
        let count = document.pageCount
        guard count > 0 else { throw ConversionError.damaged }
        let copy = PDFDocument()
        var repairs: [() -> Void] = []
        func target(_ destination: PDFDestination?) -> (() -> PDFDestination?)? {
            guard let destination, let page = destination.page else { return nil }
            let index = document.index(for: page), point = destination.point
            return { copy.page(at: index).map { PDFDestination(page: $0, at: point) } }
        }
        func collect(_ item: PDFOutline) {
            if let target = target(item.destination ?? (item.action as? PDFActionGoTo)?.destination) {
                repairs.append { if let new = target() { item.action = PDFActionGoTo(destination: new) } }
            }
            for index in 0..<item.numberOfChildren { item.child(at: index).map(collect) }
        }
        let outline = document.outlineRoot, attributes = document.documentAttributes
        outline.map(collect)
        let pages = (0..<count).compactMap { document.page(at: $0) }
        guard pages.count == count else { throw ConversionError.damaged }
        for note in pages.flatMap(\.annotations) {
            if let target = target((note.action as? PDFActionGoTo)?.destination ?? note.destination) {
                repairs.append { if let new = target() { note.action = PDFActionGoTo(destination: new) } }
            }
        }
        for (index, page) in pages.enumerated() { copy.insert(page, at: index) }
        repairs.forEach { $0() }
        if let outline { copy.outlineRoot = outline }
        copy.documentAttributes = attributes
        guard let data = copy.dataRepresentation(), let check = PDFDocument(data: data), !check.isEncrypted, !check.isLocked, check.pageCount == count
        else { throw ConversionError.renderFailed }
        return data
    }
}

extension ConversionError {
    static let wrongPassword = ConversionError("that password isn't right")
    static let mixed = ConversionError("some of these PDFs are locked and some aren't, so drop them separately")
    static let restricted = ConversionError("its author has restricted changes to it")
    static let unusablePassword = ConversionError("that password can't be used in a PDF")
    static let notProtected = ConversionError("the password couldn't be added, so nothing was saved")
}
