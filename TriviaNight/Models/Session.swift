import Foundation

/// A team in one game. The ID matches the team's entry in the known-teams list, so its history
/// follows it from venue to venue.
struct Team: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
}

/// Every team the app has seen, at any venue.
struct KnownTeam: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var lastPlayedAt: Date?
    var lastVenueName: String?
}

/// A place the host runs trivia. Each venue keeps its own list of regular teams.
struct Venue: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var teamIDs: [UUID] = []
    var lastUsed: Date?
}

/// A team offered while the host types a name.
struct TeamSuggestion: Identifiable, Equatable {
    var id: UUID { team.id }
    let team: KnownTeam
    let detail: String       // "Last played at Brew Pub, Nov 21" or "New to the app"
}

/// Where a game stands. Saved with the game so it can be resumed later.
enum SessionPhase: String, Codable {
    case splash      // built, not started
    case playing
    case grading     // scorecard at the end of a round
    case tiebreaker
    case finished
}

/// A closest-number tiebreak between the teams tied for first.
struct TiebreakState: Codable, Equatable {
    var teamIDs: [UUID]
    var questionIDs: [String]   // served so far; the last one is on screen
    var revealed = false

    var currentID: String? { questionIDs.last }
}

struct Standing: Identifiable, Equatable {
    var id: UUID { team.id }
    let team: Team
    let score: Int
    let rank: Int        // 1-based; tied teams share a rank
}

/// One game: its settings, the exact questions picked for it in order, where the host is,
/// and the teams and scores. Everything the app needs to pick up where it left off.
struct GameSession: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var createdAt: Date
    var lastPlayedAt: Date
    var settings: GameSettings
    var questionIDs: [String]
    var index = 0
    var revealed = false
    var phase: SessionPhase = .splash
    var teams: [Team] = []
    /// Question ID → teams credited for it.
    var awards: [String: [UUID]] = [:]
    /// Questions the host has moved past; their awards can no longer be changed by tapping.
    var locked: Set<String> = []
    /// Manual corrections, team ID → points added or taken away.
    var adjustments: [UUID: Int] = [:]
    var tiebreak: TiebreakState?
    var tiebreakWinner: UUID?
    var coWinners = false
    var finishedAt: Date?
    // Added in 2.1. Optional so games saved by 2.0 still load.
    var venueID: UUID?
    var venueName: String?
    /// Round on the scorecard (0-based) while grading.
    var gradingRound: Int?
    /// When the scorecard was opened from the menu mid-round: the question to go back to.
    var gradingReturnIndex: Int?
    /// When the scorecard was opened by Finish game: finish after grading.
    var gradingFinishes: Bool?

    init(name: String? = nil, settings: GameSettings, questionIDs: [String], teams: [Team], now: Date = Date()) {
        self.name = name ?? GameSession.defaultName(for: now)
        createdAt = now
        lastPlayedAt = now
        self.settings = settings
        self.questionIDs = questionIDs
        self.teams = teams
    }

    static func defaultName(for date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE MMM d, h:mm a"
        return f.string(from: date)
    }

    var isFinished: Bool { phase == .finished }
    var hasTeams: Bool { !teams.isEmpty }

    // MARK: Scoring

    func score(for teamID: UUID, points: (String) -> Int) -> Int {
        var total = adjustments[teamID] ?? 0
        for (qid, ids) in awards where ids.contains(teamID) { total += points(qid) }
        return total
    }

    func isAwarded(_ teamID: UUID, question qid: String) -> Bool {
        awards[qid]?.contains(teamID) ?? false
    }

    /// Highest score first. Among teams tied on points, a tiebreak winner goes on top and
    /// takes rank 1 alone; otherwise tied teams share a rank. Original order breaks display ties.
    func standings(points: (String) -> Int) -> [Standing] {
        let scored = teams.enumerated().map { (offset: $0.offset, team: $0.element, score: score(for: $0.element.id, points: points)) }
        let sorted = scored.sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            let aw = a.team.id == tiebreakWinner, bw = b.team.id == tiebreakWinner
            if aw != bw { return aw }
            return a.offset < b.offset
        }
        var out: [Standing] = []
        for (i, row) in sorted.enumerated() {
            var rank = i + 1
            if i > 0, let prev = out.last, sorted[i - 1].score == row.score, sorted[i - 1].team.id != tiebreakWinner {
                rank = prev.rank
            }
            out.append(Standing(team: row.team, score: row.score, rank: rank))
        }
        return out
    }

    /// Teams sharing the top score, when two or more do.
    func tiedForFirst(points: (String) -> Int) -> [Team] {
        guard teams.count >= 2 else { return [] }
        let scores = teams.map { score(for: $0.id, points: points) }
        guard let top = scores.max() else { return [] }
        let tied = zip(teams, scores).filter { $0.1 == top }.map(\.0)
        return tied.count >= 2 ? tied : []
    }
}

/// Saved games and the host's regular team names, kept on the device in one JSON file.
final class SavedGamesStore {
    private struct File: Codable {
        var activeID: UUID?
        var sessions: [GameSession] = []
        var knownTeams: [KnownTeam] = []
        var venues: [Venue] = []
        var currentVenueID: UUID?
        /// Regular teams when no venue is picked.
        var looseTeamIDs: [UUID] = []
        var preferMirror = false

        init() {}

        enum CodingKeys: String, CodingKey {
            case activeID, sessions, knownTeams, venues, currentVenueID, looseTeamIDs, preferMirror
            case roster   // 2.0: plain team names
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            activeID = try c.decodeIfPresent(UUID.self, forKey: .activeID)
            sessions = try c.decodeIfPresent([GameSession].self, forKey: .sessions) ?? []
            knownTeams = try c.decodeIfPresent([KnownTeam].self, forKey: .knownTeams) ?? []
            venues = try c.decodeIfPresent([Venue].self, forKey: .venues) ?? []
            currentVenueID = try c.decodeIfPresent(UUID.self, forKey: .currentVenueID)
            looseTeamIDs = try c.decodeIfPresent([UUID].self, forKey: .looseTeamIDs) ?? []
            preferMirror = try c.decodeIfPresent(Bool.self, forKey: .preferMirror) ?? false
            // Bring 2.0's saved team names over as known teams on the no-venue list.
            if let names = try c.decodeIfPresent([String].self, forKey: .roster), knownTeams.isEmpty {
                for n in names {
                    let t = KnownTeam(name: n)
                    knownTeams.append(t)
                    looseTeamIDs.append(t.id)
                }
            }
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encodeIfPresent(activeID, forKey: .activeID)
            try c.encode(sessions, forKey: .sessions)
            try c.encode(knownTeams, forKey: .knownTeams)
            try c.encode(venues, forKey: .venues)
            try c.encodeIfPresent(currentVenueID, forKey: .currentVenueID)
            try c.encode(looseTeamIDs, forKey: .looseTeamIDs)
            try c.encode(preferMirror, forKey: .preferMirror)
        }
    }

    static let finishedLimit = 50

    private let url: URL?
    private var file: File

    init(url: URL? = SavedGamesStore.defaultURL) {
        self.url = url
        if let url, let data = try? Data(contentsOf: url),
           let f = try? SavedGamesStore.decoder.decode(File.self, from: data) {
            file = f
        } else {
            file = File()
        }
    }

    static var defaultURL: URL? {
        let fm = FileManager.default
        guard let dir = try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return nil }
        return dir.appendingPathComponent("saved-games.json")
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    var sessions: [GameSession] { file.sessions }
    var activeID: UUID? { file.activeID }
    var knownTeams: [KnownTeam] { file.knownTeams }
    var venues: [Venue] { file.venues.sorted { ($0.lastUsed ?? .distantPast, $1.name) > ($1.lastUsed ?? .distantPast, $0.name) } }
    var currentVenue: Venue? { file.currentVenueID.flatMap { id in file.venues.first { $0.id == id } } }
    var preferMirror: Bool { file.preferMirror }

    /// The regular teams for the current venue (or the no-venue list), in order.
    var roster: [KnownTeam] {
        let ids = currentVenue?.teamIDs ?? file.looseTeamIDs
        return ids.compactMap { id in file.knownTeams.first { $0.id == id } }
    }

    func knownTeam(_ id: UUID) -> KnownTeam? { file.knownTeams.first { $0.id == id } }

    var active: GameSession? {
        guard let id = file.activeID else { return nil }
        return file.sessions.first { $0.id == id && !$0.isFinished }
    }

    /// Unfinished games, most recently played first.
    var unfinished: [GameSession] {
        file.sessions.filter { !$0.isFinished }.sorted { $0.lastPlayedAt > $1.lastPlayedAt }
    }

    /// Finished games, most recently finished first.
    var finished: [GameSession] {
        file.sessions.filter(\.isFinished).sorted { ($0.finishedAt ?? $0.lastPlayedAt) > ($1.finishedAt ?? $1.lastPlayedAt) }
    }

    func session(id: UUID) -> GameSession? { file.sessions.first { $0.id == id } }

    func upsert(_ session: GameSession) {
        if let i = file.sessions.firstIndex(where: { $0.id == session.id }) {
            file.sessions[i] = session
        } else {
            file.sessions.append(session)
        }
        pruneFinished()
        save()
    }

    func setActive(_ id: UUID?) {
        file.activeID = id
        save()
    }

    func delete(_ id: UUID) {
        file.sessions.removeAll { $0.id == id }
        if file.activeID == id { file.activeID = nil }
        save()
    }

    func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = file.sessions.firstIndex(where: { $0.id == id }) else { return }
        file.sessions[i].name = trimmed
        save()
    }

    // MARK: Teams and venues

    /// Replaces the current venue's (or the no-venue) team list.
    func setRosterIDs(_ ids: [UUID]) {
        if let vid = file.currentVenueID, let i = file.venues.firstIndex(where: { $0.id == vid }) {
            file.venues[i].teamIDs = ids
        } else {
            file.looseTeamIDs = ids
        }
        save()
    }

    /// Finds a known team by name (ignoring case and extra spaces) or creates one.
    func team(named name: String) -> KnownTeam {
        let key = SavedGamesStore.nameKey(name)
        if let t = file.knownTeams.first(where: { SavedGamesStore.nameKey($0.name) == key }) { return t }
        let t = KnownTeam(name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        file.knownTeams.append(t)
        save()
        return t
    }

    func renameTeam(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = file.knownTeams.firstIndex(where: { $0.id == id }) else { return }
        file.knownTeams[i].name = trimmed
        save()
    }

    /// Records that these teams played tonight at this venue.
    func markPlayed(_ ids: [UUID], venueName: String?, at date: Date) {
        for id in ids {
            if let i = file.knownTeams.firstIndex(where: { $0.id == id }) {
                file.knownTeams[i].lastPlayedAt = date
                file.knownTeams[i].lastVenueName = venueName
            }
        }
        if let vid = file.currentVenueID, let i = file.venues.firstIndex(where: { $0.id == vid }) {
            file.venues[i].lastUsed = date
        }
        save()
    }

    @discardableResult
    func addVenue(_ name: String) -> Venue? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let existing = file.venues.first(where: { SavedGamesStore.nameKey($0.name) == SavedGamesStore.nameKey(trimmed) }) {
            file.currentVenueID = existing.id
            save()
            return existing
        }
        let v = Venue(name: trimmed)
        file.venues.append(v)
        file.currentVenueID = v.id
        save()
        return v
    }

    func selectVenue(_ id: UUID?) {
        file.currentVenueID = id.flatMap { id in file.venues.contains { $0.id == id } ? id : nil }
        save()
    }

    func renameVenue(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = file.venues.firstIndex(where: { $0.id == id }) else { return }
        file.venues[i].name = trimmed
        save()
    }

    func deleteVenue(_ id: UUID) {
        file.venues.removeAll { $0.id == id }
        if file.currentVenueID == id { file.currentVenueID = nil }
        save()
    }

    func setPreferMirror(_ on: Bool) {
        file.preferMirror = on
        save()
    }

    static func nameKey(_ s: String) -> String {
        s.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    private func pruneFinished() {
        let done = finished
        guard done.count > SavedGamesStore.finishedLimit else { return }
        let drop = Set(done.dropFirst(SavedGamesStore.finishedLimit).map(\.id))
        file.sessions.removeAll { drop.contains($0.id) }
    }

    private func save() {
        guard let url, let data = try? SavedGamesStore.encoder.encode(file) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
