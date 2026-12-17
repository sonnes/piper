import Foundation

/// The folder that holds the databases and caches of Piper:
/// `~/Library/Application Support/Piper`.
public enum DataFolder {
    public static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Piper")
    }

    public static var databaseURL: URL { url.appendingPathComponent("piper.sqlite") }
    public static var legacyNotesURL: URL { url.appendingPathComponent("notes.sqlite") }
    public static var legacyFeedsURL: URL { url.appendingPathComponent("Feeds.sqlite") }
}
