import Agents
import Foundation
import PiperDatabase

/// Adapts `PiperDatabase`'s `sessions` table to `Agents.SessionStorage`.
final class DatabaseSessionStorage: SessionStorage {

    private let database: PiperDatabase
    private let protectedSessionIDs: () -> Set<String>

    init(database: PiperDatabase, protectedSessionIDs: @escaping () -> Set<String> = { [] }) {
        self.database = database
        self.protectedSessionIDs = protectedSessionIDs
    }

    func loadSessions() throws -> [Data] {
        try database.sessions().map { Data($0.data.utf8) }
    }

    func saveSession(id: UUID, folder: String, updatedAt: Date, data: Data) throws {
        let header = try? JSONDecoder().decode(SessionHeader.self, from: data)
        let record = SessionRecord(
            id: id.uuidString,
            folder: folder,
            agentID: header?.agentID ?? AgentDefinition.claudeCodeID,
            resumeID: header?.resumeToken,
            state: header?.state ?? "idle",
            unread: header?.unread ?? false,
            data: String(decoding: data, as: UTF8.self),
            updatedAt: updatedAt
        )
        try database.saveSession(record)
    }

    func deleteSession(id: UUID) throws {
        try database.deleteSession(id: id.uuidString)
    }

    func keepNewestSessions(_ count: Int) throws {
        _ = try database.keepNewestSessions(count, keeping: protectedSessionIDs())
    }
}

private struct SessionHeader: Decodable {
    let agentID: String?
    let resumeToken: String?
    let state: String?
    let unread: Bool?

    private enum CodingKeys: String, CodingKey {
        case agentID, state, unread
        case resumeToken = "claudeSessionID"
    }
}
