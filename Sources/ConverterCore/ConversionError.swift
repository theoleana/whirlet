public enum ConversionError: Error, Equatable {
    case unsupported, isFolder, missing, damaged, empty
    case unreadable(String)
    case cannotWrite(String)
    case passwordProtected
    case officeMissing, officeFailed, timedOut
    case renderFailed
    case alreadyPDF, alreadySmall, onlyOnePage, noText, nothingToMerge

    public var message: String {
        switch self {
        case .unsupported: return "this type of file isn't supported"
        case .isFolder: return "folders aren't supported"
        case .missing: return "the file could not be found"
        case .damaged: return "the file is damaged or incomplete"
        case .empty: return "the file is empty"
        case .unreadable(let why): return "couldn't be opened (\(why))"
        case .cannotWrite(let why): return "couldn't save the result (\(why))"
        case .passwordProtected: return "it's protected with a password"
        case .officeMissing: return "this needs LibreOffice, which isn't in your Applications folder"
        case .officeFailed: return "LibreOffice couldn't open it. It may be damaged or password-protected"
        case .timedOut: return "it took too long, so I stopped"
        case .renderFailed: return "the pages couldn't be drawn"
        case .alreadyPDF: return "it's already a PDF"
        case .alreadySmall: return "it's already about as small as it gets, so nothing was saved"
        case .onlyOnePage: return "it only has one page"
        case .noText: return "it has no text to copy (it may be a scan)"
        case .nothingToMerge: return "merging needs at least two readable files"
        }
    }
}
