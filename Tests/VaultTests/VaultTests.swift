import XCTest
@testable import Vault

final class VaultTests: XCTestCase {

    private var root: URL!
    private var vault: Vault!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("VaultTests-" + UUID().uuidString, isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        vault = Vault(path: root.path)
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
            try FileManager.default.removeItem(at: root)
        }
        try super.tearDownWithError()
    }

    // MARK: Helpers

    private func write(_ text: String, to path: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func file(_ path: String, in scan: VaultScan) throws -> VaultFile {
        try XCTUnwrap(scan.files.first { $0.relativePath == path }, "\(path) is not in the scan")
    }

    // MARK: Scan

    func testFileWithoutFrontmatterIsListedAndReportsNoProblem() throws {
        try write("# Loose note\n\nNo metadata here.\n", to: "loose.md")
        let scan = try vault.scan()
        XCTAssertEqual(scan.problems, [])
        let file = try file("loose.md", in: scan)
        XCTAssertNil(file.frontmatterProblem)
        XCTAssertTrue(file.isText)
        XCTAssertEqual(file.body, "# Loose note\n\nNo metadata here.\n")
    }

    func testScanReadsOnlyTheHeaderOfALargeTextFile() throws {
        let body = String(repeating: "Line of text.\n", count: Vault.headerSize / 8)
        try write("---\ntitle: Large note\n---\n# Heading\n" + body, to: "large.md")
        try write("# Small\n", to: "small.md")
        let scan = try vault.scan()

        let large = try file("large.md", in: scan)
        XCTAssertTrue(large.isText)
        XCTAssertTrue(large.isHeaderOnly)
        XCTAssertNil(large.text)
        XCTAssertEqual(large.body, "")
        XCTAssertEqual(large.title, "Large note")
        XCTAssertGreaterThan(large.size, Vault.headerSize)

        let small = try file("small.md", in: scan)
        XCTAssertFalse(small.isHeaderOnly)
        XCTAssertEqual(small.text, "# Small\n")
        XCTAssertEqual(small.title, "Small")

        let whole = try vault.file("large.md")
        XCTAssertFalse(whole.isHeaderOnly)
        XCTAssertEqual(whole.body, "# Heading\n" + body)
        XCTAssertEqual(try vault.scannedFile("large.md"), large)
        XCTAssertTrue(try vault.scannedFile("large.md").isHeaderOnly)
    }

    func testHeaderThatEndsInsideACharacterDecodes() {
        let data = Data("é".utf8) + Data("é".utf8.prefix(1))
        XCTAssertEqual(Vault.decodeHeader(data), "é")
        XCTAssertNil(Vault.decodeHeader(Data([0xFF, 0xFF, 0xFF, 0xFF, 0xFF])))
    }

    func testFrontmatterGivesTheTitleAndBody() throws {
        try write("---\ntitle: Payment retries\nowner: platform\n---\n\n# Retries\n\nBody.\n", to: "notes/retries.md")
        let file = try file("notes/retries.md", in: try vault.scan())
        XCTAssertEqual(file.title, "Payment retries")
        XCTAssertEqual(file.body, "\n# Retries\n\nBody.\n")
        XCTAssertEqual(file.folder, "notes")
        XCTAssertEqual(file.name, "retries.md")
        XCTAssertNil(file.frontmatterProblem)
    }

    func testNonMarkdownTextFileIsListed() throws {
        try write("port = 8080\n", to: "server.toml")
        try write("plain text\n", to: "notes.txt")
        let scan = try vault.scan()
        XCTAssertEqual(scan.problems, [])
        XCTAssertTrue(try file("server.toml", in: scan).isText)
        XCTAssertEqual(try file("notes.txt", in: scan).text, "plain text\n")
    }


    func testOnlyMarkdownUsesFrontmatterAndHeadingTitles() throws {
        let text = "---\ntitle: Metadata-like text\n---\n# Literal heading\n"
        for name in ["literal.txt", "literal.json", "literal.html"] {
            try write(text, to: name)
            let document = try vault.file(name)
            XCTAssertFalse(document.isMarkdown)
            XCTAssertEqual(document.title, name)
            XCTAssertEqual(document.body, text)
        }
        try write(text, to: "Note.MARKDOWN")
        XCTAssertTrue(try vault.file("Note.MARKDOWN").isMarkdown)
        XCTAssertEqual(try vault.file("Note.MARKDOWN").title, "Metadata-like text")
    }

    func testIndexAndLogGetNoSpecialTreatment() throws {
        try write("# Overview text\n", to: "index.md")
        try write("# Log text\n", to: "log.md")
        try write("# Other\n", to: "other.md")
        let scan = try vault.scan()
        XCTAssertEqual(scan.problems, [])
        XCTAssertEqual(scan.files.map(\.relativePath), ["index.md", "log.md", "other.md"])
        XCTAssertEqual(try file("index.md", in: scan).title, "Overview text")
        XCTAssertEqual(try file("log.md", in: scan).title, "Log text")
    }

    func testBrokenFrontmatterKeepsTheFileInTheList() throws {
        try write("---\ntitle: [unclosed\n---\n\nBody.\n", to: "broken.md")
        let scan = try vault.scan()
        let file = try file("broken.md", in: scan)
        XCTAssertNotNil(file.frontmatterProblem)
        XCTAssertEqual(file.body, "\nBody.\n")
    }

    func testBinaryFileIsListedAsNonText() throws {
        let url = root.appendingPathComponent("image.bin")
        try Data([0x00, 0x01, 0xFF, 0xFE]).write(to: url)
        let scan = try vault.scan()
        XCTAssertEqual(scan.problems, [])
        let file = try file("image.bin", in: scan)
        XCTAssertFalse(file.isText)
        XCTAssertNil(file.text)
        XCTAssertEqual(file.size, 4)
        XCTAssertEqual(file.title, "image.bin")
    }

    func testScanSkipsHiddenFilesAndBuildFolders() throws {
        try write("keep\n", to: "keep.md")
        try write("hidden\n", to: ".hidden.md")
        try write("dependency\n", to: "node_modules/left-pad/index.js")
        try write("dependency\n", to: "venv/lib/thing.py")
        try write("cache\n", to: "__pycache__/thing.pyc")
        let scan = try vault.scan()
        XCTAssertEqual(scan.files.map(\.relativePath), ["keep.md"])
        XCTAssertEqual(scan.folders, [])
        XCTAssertEqual(scan.problems, [])
    }

    func testScanListsFoldersThatHoldNoFile() throws {
        try write("note\n", to: "notes/a.md")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("decisions"),
                                                withIntermediateDirectories: true)
        try write("keep\n", to: "references/skills/.gitkeep")
        let scan = try vault.scan()
        XCTAssertEqual(scan.files.map(\.relativePath), ["notes/a.md"])
        XCTAssertEqual(scan.folders, ["decisions", "notes", "references", "references/skills"])
    }

    func testUnreadableFileBecomesAProblemAndTheScanContinues() throws {
        try XCTSkipIf(geteuid() == 0, "The root user reads a file with no permission bits.")
        try write("readable\n", to: "readable.md")
        let locked = root.appendingPathComponent("locked.md")
        try Data("secret\n".utf8).write(to: locked)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        let scan = try vault.scan()
        XCTAssertEqual(scan.files.map(\.relativePath), ["readable.md"])
        XCTAssertEqual(scan.problems.count, 1)
        XCTAssertTrue(scan.problems[0].hasPrefix("locked.md:"), scan.problems[0])
    }

    func testMissingRootThrows() throws {
        let absent = Vault(path: root.appendingPathComponent("absent", isDirectory: true).path)
        XCTAssertThrowsError(try absent.scan())
    }

    func testFileRootThrows() throws {
        try write("not a folder\n", to: "file.md")
        let vault = Vault(path: root.appendingPathComponent("file.md").path)
        XCTAssertThrowsError(try vault.scan())
    }

    // MARK: Titles

    func testTitlePrefersFrontmatterThenHeadingThenFileName() throws {
        try write("---\ntitle: From metadata\n---\n\n# From heading\n", to: "a.md")
        try write("\n# From heading\n\nBody.\n", to: "b.md")
        try write("Body with no heading.\n", to: "c-file.md")
        let scan = try vault.scan()
        XCTAssertEqual(try file("a.md", in: scan).title, "From metadata")
        XCTAssertEqual(try file("b.md", in: scan).title, "From heading")
        XCTAssertEqual(try file("c-file.md", in: scan).title, "c-file")
    }

    // MARK: Containment

    func testPathTraversalThrows() throws {
        XCTAssertThrowsError(try vault.containedURL("../../etc/passwd"))
        XCTAssertThrowsError(try vault.containedURL("notes/../../escape.md"))
        XCTAssertThrowsError(try vault.containedURL("../../outside.md", relativeTo: "notes/deep.md"))
        XCTAssertThrowsError(try vault.containedURL("/../escape.md"))
    }

    func testContainedURLResolvesPathsInsideTheVault() throws {
        try write("body\n", to: "notes/one.md")
        XCTAssertEqual(try vault.containedURL("notes/one.md").path, root.appendingPathComponent("notes/one.md").path)
        XCTAssertEqual(try vault.containedURL("/notes/one.md").path, root.appendingPathComponent("notes/one.md").path)
        XCTAssertEqual(
            try vault.containedURL("one.md", relativeTo: "notes/two.md").path,
            root.appendingPathComponent("notes/one.md").path
        )
    }

    func testContainedURLRefusesAPathThroughASymbolicLink() throws {
        try write("body\n", to: "real/one.md")
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("link"),
            withDestinationURL: root.appendingPathComponent("real")
        )
        XCTAssertThrowsError(try vault.containedURL("link/one.md"))
    }

    func testScanDoesNotFollowSymbolicLinks() throws {
        let outside = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("VaultOutside-" + UUID().uuidString, isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        try Data("outside\n".utf8).write(to: outside.appendingPathComponent("secret.md"))

        try write("inside\n", to: "inside.md")
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("linked-folder"),
            withDestinationURL: outside
        )
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("linked-file.md"),
            withDestinationURL: outside.appendingPathComponent("secret.md")
        )
        let scan = try vault.scan()
        XCTAssertEqual(scan.files.map(\.relativePath), ["inside.md"])
        XCTAssertEqual(scan.problems, [])
    }

    // MARK: Read and write

    func testWriteThenReadReturnsTheFile() throws {
        try vault.write("---\ntitle: Written\n---\n\n# Written\n", to: "drafts/new.md")
        let file = try vault.file("drafts/new.md")
        XCTAssertEqual(file.relativePath, "drafts/new.md")
        XCTAssertEqual(file.title, "Written")
        XCTAssertEqual(file.body, "\n# Written\n")
        XCTAssertTrue(file.isText)
    }

    func testWriteRefusesAPathOutsideTheVault() throws {
        XCTAssertThrowsError(try vault.write("bad", to: "../escape.md"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.deletingLastPathComponent().appendingPathComponent("escape.md").path))
    }

    func testWriteDataThenReadReturnsTheSameBytes() throws {
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0xFF])
        try vault.write(bytes, to: "note.assets/image.png")
        XCTAssertEqual(try vault.read("note.assets/image.png"), bytes)
    }

    func testFreeNameAddsANumberWhileTheNameIsTaken() throws {
        XCTAssertEqual(vault.freeName("talk", ext: "md", in: "notes"), "notes/talk.md")
        try write("one", to: "notes/talk.md")
        try write("two", to: "notes/talk-2.md")
        XCTAssertEqual(vault.freeName("talk", ext: "md", in: "notes"), "notes/talk-3.md")
        XCTAssertEqual(vault.freeName("talk", ext: "md", in: ""), "talk.md")
    }

    func testAppendPutsOneBlankLineBeforeTheNewText() throws {
        try write("# Plan", to: "plan.md")
        try vault.append("- Lift order\n", to: "plan.md")
        try vault.append("\n\n- Gate 4\n", to: "plan.md")
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("plan.md"), encoding: .utf8),
                       "# Plan\n\n- Lift order\n\n- Gate 4\n")
    }

    func testAppendTreatsOnlyAMissingFileAsEmpty() throws {
        try vault.append("- Lift order\n", to: "new.md")
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("new.md"), encoding: .utf8), "- Lift order\n")
        let bytes = Data([0xFF, 0xFE, 0x41])
        try bytes.write(to: root.appendingPathComponent("binary.md"))
        XCTAssertThrowsError(try vault.append("- Lift order\n", to: "binary.md"))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("binary.md")), bytes)
    }

    // MARK: Roots

    func testPathsToOneFolderGiveOneRoot() throws {
        let link = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("VaultLink-" + UUID().uuidString)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        defer { try? FileManager.default.removeItem(at: link) }
        XCTAssertEqual(Vault(path: link.path).root, vault.root)
        XCTAssertEqual(Vault(path: root.path + "/notes/..").root, vault.root)
        XCTAssertEqual(Vault(path: root.path + "/").root, vault.root)
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.resolvingSymlinksInPath()
        XCTAssertEqual(Vault(path: "~").root.path, home.path)
    }

    func testContainsOnlyPathsBelowTheRoot() {
        XCTAssertTrue(vault.contains(root.appendingPathComponent("notes/one.md")))
        XCTAssertFalse(vault.contains(root))
        XCTAssertFalse(vault.contains(root.deletingLastPathComponent().appendingPathComponent("other.md")))
    }
}
