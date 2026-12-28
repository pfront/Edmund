import Foundation

/// The vendored `beautiful-mermaid` (MIT) build behind Mermaid diagrams.
///
/// This fork ships the library inside the app (`Resources/Mermaid`) instead of
/// downloading it from Settings, so diagrams work offline from the first
/// launch. The directory is the unpacked, unmodified upstream payload:
///   `beautiful-mermaid.js`, `licenses/*`
/// The bundle carries `elkjs` (EPL-2.0) and `entities` (BSD-2-Clause) along
/// with beautiful-mermaid itself; their license texts have to stay next to it.
///
/// To update: download the new archive, check its SHA-256 against upstream's
/// pin, unpack it over `Resources/Mermaid`, and bump every constant here.
/// `MermaidPayloadTests` compares the vendored script with `scriptSHA256`, so a
/// silent change to 1.5 MB of minified JavaScript cannot go unnoticed.
public enum MermaidRelease {
    /// The upstream beautiful-mermaid release the payload was built from. It
    /// renders flowchart, state, sequence, class, ER, and XY-chart diagrams,
    /// and its `renderMermaidSVG` is synchronous (a direct ELK FakeWorker
    /// bypass), which is what lets it run inside the synchronous
    /// `DocumentHTML.full` assembly.
    public static let version = "1.1.3"

    /// Where the vendored files came from. Provenance only; never fetched.
    public static let archiveURL = URL(string: "https://github.com/I7T5/edmund-extensions/releases/download/mermaid-assets-1.1.3/beautiful-mermaid-1.1.3.tar.gz")!
    /// SHA-256 of that archive, as pinned by upstream Edmund 0.9.0.
    public static let archiveSHA256 =
        "6c7dfaeff7fbf7ef9c88eb9531ab332b929db819d75200d333e483001eef1ab7"

    public static let scriptName = "beautiful-mermaid.js"
    /// SHA-256 of the vendored script itself.
    public static let scriptSHA256 =
        "135071f07173aba0473343630291d93d0b065e76a3db4619937b8d87cf4fb86c"

    /// The vendored directory inside EdmundCore's resource bundle. Nil only in
    /// a bundle assembled without it (the Quick Look extensions).
    public static var bundledDirectory: URL? {
        Bundle.edmundCore.url(forResource: "Mermaid", withExtension: nil)
    }
}
