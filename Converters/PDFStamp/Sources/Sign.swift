import ConverterCore
import Foundation
import ImageIO
import PDFSupport

/// Puts the owner's signature on one PDF, where they placed it.
struct Sign: FileConverter {
    let info = ConverterInfo(
        id: "pdf-sign",
        option: WheelOption(id: "sign", title: "Sign", symbol: "signature", order: 250, failureTitle: "Couldn't sign {files}", group: .tools),
        accepts: ["pdf"], produces: ["pdf"], oneFileOnly: true)

    func input(for files: [URL]) throws -> InputRequest? {
        guard files.count == 1 else { throw ConversionError.onePDFToSign }
        _ = try PDFSupport.open(files[0])  // Refuses locked and damaged ones before the window opens.
        return .signature(on: files[0], hint: "Your original stays as it is.")
    }

    /// It becomes part of the page, unlike Preview's signatures, which anyone can pick up and move.
    func convert(_ file: URL, job: Job) throws -> Output {
        let signature = try job.signature(), document = try Stamp.open(file)
        guard PageArea.problem(signature.places, pageCount: document.pageCount) == nil else { throw ConversionError.badPlaces }
        guard let source = CGImageSourceCreateWithData(signature.picture as CFData, nil), let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw ConversionError.badSignature }
        let places = Dictionary(grouping: signature.places, by: \.index)
        let data = try Stamp.add(to: document, job: job, "Adding your signature") { index, view in
            { context in
                context.interpolationQuality = .high
                for place in places[index] ?? [] {
                    context.draw(picture, in: CGRect(x: place.rect.minX * view.size.width, y: (1 - place.rect.maxY) * view.size.height,
                                                     width: place.rect.width * view.size.width, height: place.rect.height * view.size.height))
                }
            }
        }
        return Output(url: try job.save(data, in: file.deletingLastPathComponent(), name: "\(file.baseName) signed", type: "pdf"))
    }
}

extension ConversionError {
    static let onePDFToSign = ConversionError("only one PDF at a time can be signed. Drop just one")
    static let badPlaces = ConversionError("the signature isn't on a page of this PDF")
    static let badSignature = ConversionError("the picture of the signature can't be read")
}
