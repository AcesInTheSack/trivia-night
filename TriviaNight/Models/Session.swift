import Foundation

struct Team: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
}

/// Where a game stands. Saved with the game so it can be resumed later.
enum SessionPhase: String, Codable {
    case splash      // built, not started
    case playing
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
        var roster: [String] = []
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
    var roster: [String] { file.roster }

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

    func setRoster(_ names: [String]) {
        file.roster = names
        save()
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
