import Foundation

public enum SyncMessageKind: String, Codable, Sendable {
    case eventBatch = "event_batch"
    case acknowledgement
    case matchPackage = "match_package"
    case fitnessSession = "fitness_session"
}

public struct WatchMatch: Codable, Equatable, Sendable {
    public let id: String
    public let homeTeamName: String
    public let awayTeamName: String
    public let format: MatchFormat
    public let scheduledAt: String
    public let homeColor: String?
    public let awayColor: String?
    /// Regular half length; phones that predate it send none, which means 45.
    public let halfMinutes: Int?
    /// Substitutions per side before the watch warns; nil for no limit.
    public let maxSubstitutions: Int?
    /// In-play substitution stoppages per side; nil when the phone sent no limits.
    public let maxSubstitutionWindows: Int?

    /// The half length to play, 45 when the phone sent none or nonsense.
    public var playedHalfMinutes: Int {
        guard let halfMinutes, (1...60).contains(halfMinutes) else { return MatchEngine.defaultHalfMinutes }
        return halfMinutes
    }

    public init(
        id: String,
        homeTeamName: String,
        awayTeamName: String,
        format: MatchFormat,
        scheduledAt: String,
        homeColor: String? = nil,
        awayColor: String? = nil,
        halfMinutes: Int? = nil,
        maxSubstitutions: Int? = nil,
        maxSubstitutionWindows: Int? = nil
    ) {
        self.id = id
        self.homeTeamName = homeTeamName
        self.awayTeamName = awayTeamName
        self.format = format
        self.scheduledAt = scheduledAt
        self.homeColor = homeColor
        self.awayColor = awayColor
        self.halfMinutes = halfMinutes
        self.maxSubstitutions = maxSubstitutions
        self.maxSubstitutionWindows = maxSubstitutionWindows
    }
}

public struct WatchRosterPlayer: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let side: MatchSide
    public let name: String
    public let number: Int?
    public let isStarter: Bool

    public init(id: String, side: MatchSide, name: String, number: Int?, isStarter: Bool) {
        self.id = id
        self.side = side
        self.name = name
        self.number = number
        self.isStarter = isStarter
    }
}

public struct WatchStaffMember: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let side: MatchSide
    public let name: String
    public let role: String?
}

public struct WatchMatchPackage: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let match: WatchMatch
    public let roster: [WatchRosterPlayer]
    public let staff: [WatchStaffMember]
    /// "follow" on a crew member's watch: their entries are a check record, not the match's record.
    /// Absent on packages from older phones, which run the match.
    public var mode: String? = nil
    /// "watch" on a quick match made on the watch: the phone learns of it from its batches.
    public var origin: String? = nil

    public var following: Bool { mode == "follow" }
    public var quick: Bool { origin == "watch" }

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        match: WatchMatch,
        roster: [WatchRosterPlayer],
        staff: [WatchStaffMember],
        mode: String? = nil,
        origin: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.match = match
        self.roster = roster
        self.staff = staff
        self.mode = mode
        self.origin = origin
    }
}

public struct EventBatch: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let batchID: UUID
    public let matchID: UUID
    public let senderDeviceID: String
    public let events: [MatchEvent]
    /// Set for a quick match made on the watch, so the phone can create it.
    public var match: WatchMatch? = nil

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        batchID: UUID = UUID(),
        matchID: UUID,
        senderDeviceID: String,
        events: [MatchEvent],
        match: WatchMatch? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.batchID = batchID
        self.matchID = matchID
        self.senderDeviceID = senderDeviceID
        self.events = events
        self.match = match
    }
}

public struct SyncAcknowledgement: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let batchID: UUID
    public let acknowledgedEventIDs: [UUID]

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        batchID: UUID,
        acknowledgedEventIDs: [UUID]
    ) {
        self.schemaVersion = schemaVersion
        self.batchID = batchID
        self.acknowledgedEventIDs = acknowledgedEventIDs
    }
}

public enum SyncEngine {
    public static func pendingEvents(
        from events: [MatchEvent],
        acknowledgedEventIDs: Set<UUID>
    ) -> [MatchEvent] {
        events
            .filter { !acknowledgedEventIDs.contains($0.id) }
            .sorted { lhs, rhs in
                lhs.occurredAt == rhs.occurredAt
                    ? lhs.id.uuidString < rhs.id.uuidString
                    : lhs.occurredAt < rhs.occurredAt
            }
    }

    public static func merge(local: [MatchEvent], incoming: [MatchEvent]) -> [MatchEvent] {
        var eventsByID = Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0) })
        for event in incoming where eventsByID[event.id] == nil {
            eventsByID[event.id] = event
        }
        return eventsByID.values.sorted { lhs, rhs in
            lhs.occurredAt == rhs.occurredAt
                ? lhs.id.uuidString < rhs.id.uuidString
                : lhs.occurredAt < rhs.occurredAt
        }
    }
}
