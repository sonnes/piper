import Foundation

/// One visit to one page.
public struct Visit: Equatable, Sendable {
    public let url: String
    /// The title of the page. Nil when the browser stored none.
    public let title: String?
    public let date: Date

    public init(url: String, title: String? = nil, date: Date) {
        self.url = url
        self.title = title
        self.date = date
    }
}

/// The visits of all profiles of one browser, with the counts of the read.
public struct HistoryRead: Sendable {
    /// The visits to sites that the block list allows.
    public let visits: [Visit]
    /// The number of visits before the block list.
    public let visitCount: Int
    public let profilesFound: Int
    public let profilesBlocked: Int
    /// The errors of the profiles that Piper can open and not read.
    public let errors: [any Error]

    public var profilesRead: Int { profilesFound - profilesBlocked - errors.count }

    /// The line for the log. It holds counts only, because the log must show nothing of the history.
    public var logLine: String {
        "History scan: profiles found \(profilesFound), read \(profilesRead), blocked \(profilesBlocked), "
            + "with an error \(errors.count); visits \(visitCount), after the block list \(visits.count)"
    }
}

/// Reads visits from the history database of a browser.
public enum HistoryReader {

    /// Reads each profile that macOS allows. A profile that fails does not stop the others.
    public static func read(_ profiles: [HistorySource], since: Date, blockedSites: [String]) -> HistoryRead {
        var visits: [Visit] = []
        var errors: [any Error] = []
        for profile in profiles where !profile.needsAccess {
            do {
                visits += try read(profile, since: since)
            } catch {
                errors.append(error)
            }
        }
        return HistoryRead(visits: visits.filter { BlockedSites.allows($0.url, list: blockedSites) }, visitCount: visits.count,
                           profilesFound: profiles.count, profilesBlocked: profiles.count(where: \.needsAccess), errors: errors)
    }

    public static func read(_ source: HistorySource, since: Date) throws -> [Visit] {
        guard let database = source.database else { return [] }
        return try DatabaseCopy.rows(of: database, sql: sql(for: source.format), since: since).compactMap { row in
            guard let url = row[0], let seconds = row[2].flatMap(Double.init) else { return nil }
            return Visit(url: url, title: row[1], date: Date(timeIntervalSince1970: seconds))
        }
    }

    /// Each format counts time from a different start. Each query gives seconds from 1970.
    private static func sql(for format: HistorySourceFormat) -> String {
        switch format {
        case .chromium:
            return """
            SELECT u.url, NULLIF(u.title, ''), v.visit_time / 1000000 - 11644473600 AS seen
            FROM visits v JOIN urls u ON v.url = u.id WHERE seen >= :since
            """
        case .firefox:
            return """
            SELECT p.url, NULLIF(p.title, ''), v.visit_date / 1000000 AS seen
            FROM moz_historyvisits v JOIN moz_places p ON v.place = p.id WHERE seen >= :since
            """
        case .safari:
            return """
            SELECT i.url, NULLIF(v.title, ''), v.visit_time + 978307200 AS seen
            FROM history_visits v JOIN history_items i ON v.history_item = i.id WHERE seen >= :since
            """
        }
    }
}
