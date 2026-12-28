import AppKit
import PDFKit

/// Draws small pictures of a PDF's pages on a queue of its own, the ones asked for last first, and keeps only the recent ones.
final class PageThumbnails {
    /// The longer side, in pixels. Changing it forgets the pictures there are.
    var side: CGFloat = 288 {
        didSet {
            guard side != oldValue else { return }
            wanted = []
            cache.removeAllObjects()
        }
    }
    /// About 150 pictures.
    static let mostMemory = 48_000_000

    private let file: URL
    private let queue = DispatchQueue(label: "page thumbnails", qos: .userInitiated)
    private let cache = NSCache<NSNumber, NSImage>()
    /// Only touched on `queue`. PDFKit keeps what it has drawn, so the document is opened afresh now and then.
    private var document: PDFDocument?
    private var drawn = 0

    // Only touched on the main thread.
    private var wanted: [Int] = []
    private var isDrawing = false
    private let stopped = Flag()
    private var isStopped: Bool { stopped.isSet }
    var onReady: ((Int, NSImage) -> Void)?
    private(set) var drawnPages = 0

    init(_ file: URL, memory: Int = PageThumbnails.mostMemory) {
        self.file = file
        cache.totalCostLimit = memory
    }

    /// Calls back on the main thread with the number of pages, or nil if the PDF can't be read.
    func open(_ done: @escaping (Int?) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.document = PDFDocument(url: self.file)
            let count = self.document.flatMap { $0.isLocked || $0.pageCount == 0 ? nil : $0.pageCount }
            DispatchQueue.main.async { done(count) }
        }
    }

    /// Reads something from the open PDF in the background, and brings it to the main thread unless the window was closed.
    /// `work` gets a closure that turns true once it isn't wanted any more.
    func read<T>(_ work: @escaping (PDFDocument, () -> Bool) -> T, _ done: @escaping (T) -> Void) {
        queue.async { [weak self, stopped] in
            guard let document = self?.document, !stopped.isSet else { return }
            let result = autoreleasepool { work(document) { stopped.isSet } }
            DispatchQueue.main.async { if !stopped.isSet { done(result) } }
        }
    }

    /// The picture if it is there; otherwise `onReady` brings it later.
    func picture(of page: Int) -> NSImage? {
        if let picture = cache.object(forKey: page as NSNumber) { return picture }
        wanted.removeAll { $0 == page }
        wanted.append(page)
        next()
        return nil
    }

    /// For pages scrolled out of sight before their turn came.
    func forget(_ page: Int) { wanted.removeAll { $0 == page } }

    func stop() {
        stopped.set()
        wanted = []
        cache.removeAllObjects()
    }

    private func next() {
        guard !isDrawing, !isStopped, let page = wanted.popLast() else { return }
        isDrawing = true
        let side = side
        queue.async { [weak self] in
            let picture = autoreleasepool { self?.draw(page, side) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.isDrawing = false
                if let picture, !self.isStopped, side == self.side {
                    self.drawnPages += 1
                    self.cache.setObject(picture.image, forKey: page as NSNumber, cost: picture.bytes)
                    self.onReady?(page, picture.image)
                }
                self.next()
            }
        }
    }

    private func draw(_ index: Int, _ side: CGFloat) -> (image: NSImage, bytes: Int)? {
        drawn += 1
        // If the file is gone by now, the document that is still open goes on working.
        if drawn % 60 == 0, let fresh = PDFDocument(url: file), fresh.pageCount == document?.pageCount { document = fresh }
        guard let page = document?.page(at: index) else { return nil }
        let box = page.bounds(for: .cropBox), sideways = page.rotation % 180 != 0
        let size = sideways ? CGSize(width: box.height, height: box.width) : box.size
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return nil }
        let scale = side / max(size.width, size.height)
        let width = max(Int(size.width * scale), 1), height = max(Int(size.height * scale), 1)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .medium
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .cropBox, to: context)
        guard let picture = context.makeImage() else { return nil }
        return (NSImage(cgImage: picture, size: NSSize(width: CGFloat(width) / 2, height: CGFloat(height) / 2)), context.bytesPerRow * height)
    }
}

/// Set on one thread and read on another.
private final class Flag {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}
