import Testing
import Foundation
import CryptoKit
@testable import EdmundCore
@testable import edmd

@Suite("Mermaid — payload scaffold")
struct MermaidPayloadTests {

    // MARK: Fence recognition

    @Test("A mermaid info string selects the renderer, other languages don't")
    func fenceRecognition() {
        #expect(MermaidSyntax.matches(language: "mermaid"))
        // Mermaid permits whitespace after the language name, so only the
        // first info-string word decides.
        #expect(MermaidSyntax.matches(language: "mermaid  "))
        #expect(MermaidSyntax.matches(language: "mermaid theme=dark"))
        #expect(MermaidSyntax.matches(language: "MERMAID"))
        #expect(MermaidSyntax.matches(language: "Mermaid"))

        #expect(!MermaidSyntax.matches(language: "swift"))
        #expect(!MermaidSyntax.matches(language: "mermaidjs"))
        #expect(!MermaidSyntax.matches(language: ""))
        #expect(!MermaidSyntax.matches(language: nil))
    }

    // MARK: Vendored files

    @Test("The vendored script is the pinned build, with its licenses beside it")
    func vendoredFiles() throws {
        let dir = try #require(MermaidRelease.bundledDirectory)
        let script = try Data(contentsOf: dir.appendingPathComponent(MermaidRelease.scriptName))
        let hash = SHA256.hash(data: script).map { String(format: "%02x", $0) }.joined()
        #expect(hash == MermaidRelease.scriptSHA256)
        // EPL-2.0 (elkjs) in particular requires the text to travel along.
        for name in ["beautiful-mermaid", "elkjs", "entities"] {
            #expect(FileManager.default.fileExists(
                atPath: dir.appendingPathComponent("licenses/LICENSE-\(name)").path))
        }
    }

    @Test("Mermaid is on until the user changes an extension's switch")
    @MainActor func enabledByDefault() {
        #expect(AppSettings.defaultEnabledExtensionIDs == [MermaidExtension.shared.id])
    }

    @Test("The library loads with the first diagram, not before")
    @MainActor func loadsLazily() {
        let renderer = MermaidRenderer()
        let style = MermaidStyle(backgroundHex: "#FFFFFF", foregroundHex: "#000000")
        #expect(renderer.svg(source: "graph TD\n A --> B", style: style) == nil)
        #expect(!renderer.isReady, "a disabled renderer must not load the library")

        renderer.isEnabled = true
        #expect(renderer.svg(source: "graph TD\n A --> B", style: style) != nil)
        #expect(renderer.isReady)
    }

    // MARK: Renderer without the library

    @Test("A renderer with no library returns nil instead of crashing")
    @MainActor func rendererNotReady() {
        let renderer = MermaidRenderer(directory: nil)
        #expect(!renderer.isReady)

        // Disabled and not available.
        #expect(renderer.svg(source: "graph TD\n A --> B", style: .init(backgroundHex: "#FFFFFF", foregroundHex: "#000000")) == nil)

        // Enabled but still not available — the caller falls back to showing
        // the fence as a plain code block.
        renderer.isEnabled = true
        #expect(renderer.svg(source: "graph TD\n A --> B", style: .init(backgroundHex: "#FFFFFF", foregroundHex: "#000000")) == nil)
    }

    @Test("Style JSON carries the page palette and sets no font")
    func styleJSON() {
        let json = MermaidStyle(backgroundHex: "#FFFFFF", foregroundHex: "#27272A").optionsJSON
        #expect(json == ##"{"bg":"#FFFFFF","fg":"#27272A"}"##)
        // Passing the editor's serif body font would risk labels overflowing
        // boxes sized by the library's Inter-calibrated width heuristic.
        #expect(!json.contains("font"))
    }

    // MARK: SVG safety filter

    @Test("The safety filter allows arrowhead refs but rejects script and network reach")
    func svgSafetyFilter() {
        // url(#…) is how every arrowhead is drawn — rejecting `url(` outright
        // would silently strip the arrowheads off every diagram.
        #expect(MermaidRenderer.isSafeSVG(#"<svg><path marker-end="url(#arrowhead)"/></svg>"#))
        #expect(MermaidRenderer.isSafeSVG(#"<svg><style>svg { --_line: color-mix(in srgb, var(--fg) 50%, var(--bg)); }</style></svg>"#))

        #expect(!MermaidRenderer.isSafeSVG("<svg><script>alert(1)</script></svg>"))
        #expect(!MermaidRenderer.isSafeSVG(#"<svg><image href="javascript:alert(1)"/></svg>"#))
        #expect(!MermaidRenderer.isSafeSVG("<svg><style>@import url('https://fonts.googleapis.com/x');</style></svg>"))
        #expect(!MermaidRenderer.isSafeSVG(#"<svg><rect fill="url(https://evil.example/x)"/></svg>"#))
        #expect(!MermaidRenderer.isSafeSVG(#"<svg onload="alert(1)"></svg>"#))
        #expect(!MermaidRenderer.isSafeSVG(#"<svg><foreignObject><body/></foreignObject></svg>"#))
        #expect(!MermaidRenderer.isSafeSVG(#"<svg><use href="http://evil.example/x"/></svg>"#))
    }
}
