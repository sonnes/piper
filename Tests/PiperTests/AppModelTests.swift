import Agents
import Notes
import PiperDatabase
import XCTest
@testable import Piper

@MainActor
final class AppModelTests: XCTestCase {
    func testPreferencesGoToTheInjectedDefaults() throws {
        let suite = "AppModelTests." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let keys = [AppDefaults.Key.composerDraft, AppDefaults.Key.showsFileSource,
                    AppDefaults.Key.sessionPresentation, AppDefaults.Key.captureShortcut]
        let before = keys.map { UserDefaults.standard.object(forKey: $0) as? NSObject }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("piper-model-tests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = AppModel(databaseURL: folder.appendingPathComponent("piper.sqlite"),
                             wikiPath: folder.path, preferences: preferences)

        model.composerDraft = "Draft " + suite
        model.files.showsFileSource.toggle()
        model.sessionPresentation = model.sessionPresentation == .card ? .pill : .card
        model.captureShortcut = model.captureShortcut == .shiftShift ? .controlOptionSpace : .shiftShift

        XCTAssertEqual(keys.map { UserDefaults.standard.object(forKey: $0) as? NSObject }, before)
        XCTAssertEqual(preferences.string(forKey: AppDefaults.Key.composerDraft), "Draft " + suite)
        XCTAssertEqual(preferences.bool(forKey: AppDefaults.Key.showsFileSource), model.files.showsFileSource)
        XCTAssertEqual(preferences.string(forKey: AppDefaults.Key.sessionPresentation), model.sessionPresentation.rawValue)
        XCTAssertEqual(preferences.string(forKey: AppDefaults.Key.captureShortcut), model.captureShortcut.rawValue)
    }

    func testSharesOneDatabaseAcrossNotesFeedsAndSessions() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("piper-shared-db-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let dbURL = folder.appendingPathComponent("piper.sqlite")
        let database = try PiperDatabase(url: dbURL)
        let model = AppModel(database: database, wikiPath: folder.path, preferences: temporaryDefaults())

        XCTAssertTrue(model.database === database)
        let note = try model.notes.add(body: "Shared DB note")
        let saved = try XCTUnwrap(model.feeds.saveLink(url: "https://example.com/shared", uniqueID: "https://example.com/shared", title: "Shared")).article

        let sessionID = UUID()
        let payload = Data(#"{"agentID":"claude-code","state":"idle","unread":false}"#.utf8)
        let storage = DatabaseSessionStorage(database: database)
        try storage.saveSession(id: sessionID, folder: folder.path, updatedAt: Date(), data: payload)

        let reopened = try PiperDatabase(url: dbURL)
        XCTAssertEqual(try reopened.note(id: note.id)?.body, "Shared DB note")
        XCTAssertEqual(try reopened.articleWithStatus(id: saved.id)?.article.title, "Shared")
        XCTAssertEqual(try DatabaseSessionStorage(database: reopened).loadSessions(), [payload])
    }
}
