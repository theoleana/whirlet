import Foundation

// The programs that Whirlet can download. To move to a newer version, change version, address, sizes and checksum together,
// check the signature by hand, and try a real download: see docs/ADDING_A_CONVERTER.md.
extension Download {
    /// GPL-2.0-or-later. Published checksum: the "digest" that GitHub shows for the file.
    public static let pandoc = Download(
        id: "pandoc", name: "pandoc", maker: "John MacFarlane", purpose: "turns Markdown into Word and PowerPoint files, and back", version: "3.15",
        address: URL(string: "https://github.com/jgm/pandoc/releases/download/3.15/pandoc-3.15-arm64-macOS.zip")!,
        bytes: 46_507_246, installedBytes: 206_000_000, sha256: "71b87dae3a842e217588afcc2a263562eed7e97c262b15793721d7a687f17903",
        root: "pandoc-3.15-arm64", programs: "bin", main: "pandoc", own: ["/opt/homebrew/bin", "/usr/local/bin"],
        team: "5U2WKE6DES", signed: ["bin/pandoc"])

    /// Many free licences, mostly LPPL and GPL; the texts are inside. The full bundle, because the smaller one has no makeindex.
    /// Programs signed by Richard Koch, who builds TeX for the Mac.
    public static let tinyTeX = Download(
        id: "tinytex", name: "LaTeX (TinyTeX)", maker: "Yihui Xie and the TeX Live team", purpose: "turns LaTeX documents into PDFs", version: "2026.12.04",
        address: URL(string: "https://github.com/rstudio/tinytex-releases/releases/download/v2026.12.04/TinyTeX-darwin-v2026.12.04.tar.xz")!,
        bytes: 210_202_068, installedBytes: 567_000_000, sha256: "c6b2be2473875aca88d46377b02747ec894e74622179c47c5211841be5be6e73",
        root: "TinyTeX", programs: "bin/universal-darwin", main: "pdflatex", own: ["/opt/homebrew/bin", "/Library/TeX/texbin", "/usr/local/bin"],
        team: "RBGCY5RJWM", signed: ["pdftex", "xetex", "xdvipdfmx", "luahbtex", "bibtex", "makeindex"].map { "bin/universal-darwin/\($0)" })

    /// MPL-2.0. From the archive, because the usual address passes people on to other servers and stops working with the next version.
    public static let libreOffice = Download(
        id: "libreoffice", name: "LibreOffice", maker: "The Document Foundation", purpose: "opens Word, Excel, PowerPoint and OpenDocument files", version: "26.8.4",
        address: URL(string: "https://downloadarchive.documentfoundation.org/libreoffice/old/26.8.4.1/mac/aarch64/LibreOffice_26.8.4.1_MacOS_aarch64.dmg")!,
        bytes: 301_958_954, installedBytes: 846_000_000, sha256: "1629464ee5531ffc20f22a9136ec0161931de99d79ca0013e5cab547117dcf5d",
        root: "LibreOffice", programs: "Contents/MacOS", main: "soffice", own: ["/Applications/LibreOffice.app/Contents/MacOS"],
        team: "7P5S3ZLCN7", signed: [""])
}
