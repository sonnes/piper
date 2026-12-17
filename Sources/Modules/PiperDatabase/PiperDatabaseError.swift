import Foundation

/// An error returned by `PiperDatabase` or `PiperMigration`.
public struct PiperDatabaseError: LocalizedError, Equatable, Sendable {

    // MARK: - Properties

    public let message: String
    public var errorDescription: String? { message }

    // MARK: - Initialization

    public init(_ message: String) {
        self.message = message
    }
}
