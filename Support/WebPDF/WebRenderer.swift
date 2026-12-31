import AppKit
import ConverterCore
import UniformTypeIdentifiers
import WebKit

/// Prints a web page to an A4 PDF with the system's own web engine, in a window that is never shown.
/// Everything here happens on the main thread, except waiting for the result.
/// Scripts are off and nothing is loaded from the internet: a page may only use files from its own folder.
public final class WebRenderer: NSObject, WKNavigationDelegate, WKURLSchemeHandler {
    static let timeout: TimeInterval = 90
    private static let scheme = "fileconverter"
    private static let pageURL = URL(string: "\(scheme)://page/")!
    /// Block everything, then allow only our own scheme and data embedded in the page.
    private static let rules = """
        [{"trigger":{"url-filter":".*"},"action":{"type":"block"}},
         {"trigger":{"url-filter":"^\(scheme):"},"action":{"type":"ignore-previous-rules"}},
         {"trigger":{"url-filter":"^data:"},"action":{"type":"ignore-previous-rules"}}]
        """

    private let html: Data
    private let folder: URL?
    /// The renderer's own. If the folder disappears while printing starts, macOS sends the page to the printer instead, so it is
    /// removed only when nothing is being printed: see `discard`.
    private let folderForOutput: URL
    private var output: URL { folderForOutput.appendingPathComponent("page.pdf") }
    /// Set if macOS ever turned saving into printing. Then nothing more is made until the app is opened again.
    private(set) static var wentToPrinter = false
    /// Tests may only run where the printing system is out of reach: scripts/test.sh sees to it.
    private static let isAllowed = NSClassFromString("XCTestCase") == nil || ProcessInfo.processInfo.environment["FC_PRINTING_BLOCKED"] == "1"
    private let landscape: Bool
    private let rulesFolder: URL
    private var finish: ((Bool) -> Void)?
    private var window: NSWindow?
    private var webView: WKWebView?
    private var didStart = false
    /// macOS doesn't keep the object it reports to when printing is done, so it keeps itself until then, even after stop().
    private var untilPrinted: WebRenderer?
    private var isDiscarded = false

    /// Waits for the result, so it must not be called on the main thread.
    public static func pdf(_ html: String, folder: URL?, landscape: Bool = false, job: Job) throws -> Data {
        try pdf(html, folder: folder, landscape: landscape, job: job, timeout: timeout)
    }

    /// Tests use shorter limits.
    static func pdf(_ html: String, folder: URL?, landscape: Bool = false, job: Job, timeout: TimeInterval) throws -> Data {
        precondition(!Thread.isMainThread)
        guard isAllowed else { throw ConversionError("tests that make PDFs from web content need scripts/test.sh") }
        return try job.withTemporaryFolder { temporary in
            let done = DispatchSemaphore(value: 0)
            var succeeded = false
            let renderer = DispatchQueue.main.sync {
                WebRenderer(html: html, folder: folder, landscape: landscape, rulesFolder: temporary)
            }
            // At once, and not only when macOS lets go of the renderer: what was printed may be private.
            defer { DispatchQueue.main.sync { renderer.discard() } }
            DispatchQueue.main.async { renderer.start { succeeded = $0; done.signal() } }
            let inTime = done.wait(timeout: .now() + timeout) == .success
            DispatchQueue.main.sync { renderer.stop() }
            guard inTime else { throw ConversionError.timedOut }
            guard succeeded, let data = try? Data(contentsOf: renderer.output), CGPDFDocument(CGDataProvider(data: data as CFData)!) != nil
            else { throw ConversionError.renderFailed }
            return data
        }
    }

    private init(html: String, folder: URL?, landscape: Bool, rulesFolder: URL) {
        self.html = Data(html.utf8)
        self.folder = folder?.resolvingSymlinksInPath()
        folderForOutput = TemporaryFolder.new()
        self.landscape = landscape
        self.rulesFolder = rulesFolder
    }

    deinit { removeOutput() }

    private func removeOutput() { try? FileManager.default.removeItem(at: folderForOutput) }

    /// The result was read or isn't wanted any more. If the page is still being printed, its folder goes right after that.
    private func discard() {
        dispatchPrecondition(condition: .onQueue(.main))
        isDiscarded = true
        if untilPrinted == nil { removeOutput() }
    }

    private func start(_ finish: @escaping (Bool) -> Void) {
        self.finish = finish
        guard let store = WKContentRuleListStore(url: rulesFolder) else { return end(false) }
        store.compileContentRuleList(forIdentifier: "local-only", encodedContentRuleList: Self.rules) { [weak self] list, _ in
            guard let self, self.finish != nil else { return }
            guard let list else { return self.end(false) }  // Never load a page without the block in place.
            self.load(with: list)
        }
    }

    private func load(with rules: WKContentRuleList) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.shouldPrintBackgrounds = true
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.userContentController.add(rules)
        configuration.setURLSchemeHandler(self, forURLScheme: Self.scheme)
        let size = landscape ? NSSize(width: 842, height: 595) : NSSize(width: 595, height: 842)
        let webView = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: configuration)
        webView.appearance = NSAppearance(named: .aqua)  // Paper is white even in Dark Mode.
        webView.navigationDelegate = self
        let window = NSWindow(contentRect: webView.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        self.webView = webView
        self.window = window
        webView.load(URLRequest(url: Self.pageURL))
    }

    private func stop() {
        dispatchPrecondition(condition: .onQueue(.main))
        finish = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        if untilPrinted == nil { close() }  // Otherwise the page is still being drawn.
    }

    private func close() {
        webView = nil
        window = nil
    }

    private func end(_ success: Bool) {
        dispatchPrecondition(condition: .onQueue(.main))
        let report = finish
        finish = nil
        report?(success)
    }

    // MARK: Loading

    public func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // The page itself, once. Redirects and refreshes to anywhere else are refused.
        if action.targetFrame?.isMainFrame ?? true {
            decisionHandler(didStart ? .cancel : .allow)
            didStart = true
        } else {
            decisionHandler(["\(Self.scheme)", "data", "about"].contains(action.request.url?.scheme) ? .allow : .cancel)
        }
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { end(false) }
    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { end(false) }
    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { end(false) }

    public func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let url = task.request.url!
        func reply(_ data: Data, _ mime: String, _ encoding: String?) {
            task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: encoding))
            task.didReceive(data)
            task.didFinish()
        }
        if url == Self.pageURL { return reply(html, "text/html", "utf-8") }
        guard let file = localFile(for: url), let data = try? Data(contentsOf: file) else {
            return task.didFailWithError(URLError(.fileDoesNotExist))
        }
        reply(data, UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream", nil)
    }

    public func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    /// A file inside the page's own folder, or nil. Links that lead out of the folder don't count.
    private func localFile(for url: URL) -> URL? {
        guard let folder else { return nil }
        let file = folder.appendingPathComponent(url.path).standardizedFileURL.resolvingSymlinksInPath()
        guard file.path.hasPrefix(folder.path + "/"),
              (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
        return file
    }

    // MARK: Printing

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard finish != nil, let window else { return }
        guard !Self.wentToPrinter else { return end(false) }
        do {
            try FileManager.default.createDirectory(at: folderForOutput, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Data().write(to: output)
        } catch { return end(false) }  // Never print without a place for the file.
        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 595.28, height: 841.89)  // A4
        info.orientation = landscape ? .landscape : .portrait
        info.topMargin = 45; info.bottomMargin = 45; info.leftMargin = 45; info.rightMargin = 45
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = output
        let print = webView.printOperation(with: info)
        print.showsPrintPanel = false
        print.showsProgressPanel = false
        print.view?.frame = webView.bounds
        // Saving to our own file, or not at all.
        guard print.printInfo.jobDisposition == .save, FileManager.default.isWritableFile(atPath: output.path),
              print.printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] as? URL == output else { return end(false) }
        untilPrinted = self
        print.runModal(for: window, delegate: self, didRun: #selector(printed(_:success:context:)), contextInfo: nil)
    }

    @objc private func printed(_ operation: NSPrintOperation, success: Bool, context: UnsafeMutableRawPointer?) {
        // Prints on a thread of its own, and reports from there.
        let isSaved = operation.printInfo.jobDisposition == .save
        DispatchQueue.main.async { [self] in
            if !isSaved { Self.wentToPrinter = true }
            let isStopped = finish == nil
            end(success)
            if isStopped { close() }
            untilPrinted = nil
            if isDiscarded { removeOutput() }
        }
    }
}
