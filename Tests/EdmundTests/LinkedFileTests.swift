import Testing
import Foundation
@testable import EdmundCore

/// What following a link to a local file opens it in.
@Suite("Links to files")
struct LinkedFileTests {

    /// The files are empty or plain text: the kind goes by name and type only.
    @Test("A link to a file shows it and runs nothing", arguments: [
        ("a.md", .inEdmund), ("a.txt", .inEdmund), ("a.html", .inEdmund), ("a.json", .inEdmund),
        ("a.ts", .inEdmund), ("README", .inEdmund),
        ("a.sh", .inEdmund), ("a.command", .inEdmund), ("a.py", .inEdmund), ("a.scpt", .inEdmund),
        ("a.png", .inQuickLook), ("a.JPG", .inQuickLook), ("a.svg", .inQuickLook),
        ("a.pdf", .inQuickLook), ("a.mp3", .inQuickLook), ("a.mov", .inQuickLook),
        ("a.docx", .inQuickLook), ("a.zip", .inQuickLook), ("a.pkg", .inQuickLook),
        ("a.dmg", .inQuickLook), ("a.terminal", .inQuickLook),
        ("a.jar", .inQuickLook), ("a.unheard-of", .inQuickLook),
        ("a.webloc", .revealOnly), ("a.inetloc", .revealOnly), ("a.fileloc", .revealOnly),
    ] as [(String, LinkedFileOpening)])
    func linkedFileOpening(name: String, expected: LinkedFileOpening) throws {
        try withFolder { dir in
            let file = dir.appendingPathComponent(name)
            try Data("x".utf8).write(to: file)
            #expect(LinkedFileOpening(for: file) == expected)
        }
    }

    @Test("Folders open in Edmund, apps are only shown, and an alias isn't what it is named")
    func linkedFolderAppAlias() throws {
        try withFolder { dir in
            let fm = FileManager.default
            let folder = dir.appendingPathComponent("v1.2"), app = dir.appendingPathComponent("a.app")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try fm.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            #expect(LinkedFileOpening(for: folder) == .inEdmund)
            #expect(LinkedFileOpening(for: app) == .revealOnly)

            let alias = dir.appendingPathComponent("photo.png")
            try URL.writeBookmarkData(app.bookmarkData(options: .suitableForBookmarkFile), to: alias)
            #expect(LinkedFileOpening(for: alias) == .revealOnly)

            let missing = dir.appendingPathComponent("gone.zip")
            #expect(LinkedFileOpening(for: missing) == .inEdmund)
        }
    }

    private func withFolder(_ body: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("linked-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir)
    }
}
