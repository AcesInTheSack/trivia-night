import Foundation
import Observation

enum Screen: Equatable {
    case setup, splash, game, tiebreaker, end
}

/// What happens if an Edit Game change is applied: how many questions are still to come,
/// and how many unplayed ones the new mix has for them.
struct EditPreview: Equatable {
    let remaining: Int
    let unplayed: Int
    let available: Int
    var willRepeat: Bool { unplayed < remaining }
    var willShorten: Bool { available < remaining }
}

@Observable
final class AppModel {
    /// The one model both screens share: the host's device and the TV.
    static var shared = AppModel()

    let bank: QuestionBank
    let history: PlayHistory
    let store: SavedGamesStore
    var settings = GameSettings()
    var screen: Screen = .setup

    /// Teams for the next game, prefilled from the names saved on the device.
    var roster: [Team]

    private(set) var session: GameSession?
    private(set) var game: [Question] = []
    /// When the countdown started; nil means it's full and paused.
    private(set) var timerStartedAt: Date?

    /// Set by the TV scene. With a second screen, the device shows host controls and the TV shows the room's view.
    var externalDisplayConnected = false
    /// Host chose to put the standings on the TV.
    var showScoresOnTV = false
    /// Offered on launch when a game was left mid-way.
    var resumeOffer: GameSession?
    /// CI screenshots only: a sheet or view to open on launch ("scores", "saved", "room").
    var demoPanel: String?

    private var usedLastGame: Set<String> = []
    /// Bumped when history changes so views showing counts refresh.
    private(set) var historyVersion = 0
    /// Bumped when saved games change so the Saved Games list refreshes.
    private(set) var savedVersion = 0

    private let now: () -> Date

    init(bank: QuestionBank = .loadBundled(),
         history: PlayHistory = PlayHistory(),
         store: SavedGamesStore = SavedGamesStore(),
         now: @escaping () -> Date = Date.init) {
        self.bank = bank
        self.history = history
        self.store = store
        self.now = now
        roster = store.roster.map { Team(name: $0) }
        let defaults = ["History", "Science", "Pop Culture", "Movies & Entertainment"]
        settings.selected = Set(defaults.filter { bank.category(named: $0) != nil })
        resumeOffer = store.active
    }

    // MARK: Setup

    var selectedCategories: [Category] {
        bank.categories.filter { settings.selected.contains($0.name) }
    }

    var maxQuestions: Int {
        if settings.random { return max(1, bank.totalQuestions) }
        return max(1, selectedCategories.reduce(0) { $0 + $1.questions.count })
    }

    var canStart: Bool { settings.random || !settings.selected.isEmpty }

    func toggle(_ category: String) {
        if settings.selected.contains(category) {
            settings.selected.remove(category)
        } else {
            settings.selected.insert(category)
        }
        clampCount()
    }

    func selectAll() {
        settings.selected = Set(bank.categories.map(\.name))
        clampCount()
    }

    func clearAll() {
        settings.selected = []
        clampCount()
    }

    func setQuestionCount(_ n: Int) {
        settings.questionCount = n
        clampCount()
    }

    func setRandom(_ on: Bool) {
        settings.random = on
        clampCount()
    }

    func clampCount() {
        settings.questionCount = min(max(1, settings.questionCount), maxQuestions)
    }

    func categoryDifficulty(_ name: String) -> Int {
        settings.categoryDifficulty[name] ?? settings.difficulty
    }

    func setCategoryDifficulty(_ name: String, _ value: Int) {
        settings.categoryDifficulty[name] = value
    }

    // MARK: Teams (setup)

    func addRosterTeam(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        roster.append(Team(name: trimmed))
        saveRoster()
    }

    func renameRosterTeam(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = roster.firstIndex(where: { $0.id == id }) else { return }
        roster[i].name = trimmed
        saveRoster()
    }

    func removeRosterTeam(_ id: UUID) {
        roster.removeAll { $0.id == id }
        saveRoster()
    }

    func moveRosterTeams(from source: IndexSet, to destination: Int) {
        // Same behavior as Array.move(fromOffsets:toOffset:), without needing SwiftUI here.
        let moving = source.sorted().map { roster[$0] }
        var rest = roster.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        let insertAt = destination - source.filter { $0 < destination }.count
        rest.insert(contentsOf: moving, at: max(0, min(insertAt, rest.count)))
        roster = rest
        saveRoster()
    }

    func clearRoster() {
        roster = []
        saveRoster()
    }

    private func saveRoster() {
        store.setRoster(roster.map(\.name))
    }

    // MARK: Game flow

    func startGame() {
        var rng = SystemRandomNumberGenerator()
        // Skip anything ever shown before, plus last game's picks (in case some weren't reached).
        let avoid = history.played.union(usedLastGame)
        let picked = GameBuilder.build(bank: bank, settings: settings, avoiding: avoid, rng: &rng)
        usedLastGame = Set(picked.map(\.id))
        let s = GameSession(settings: settings, questionIDs: picked.map(\.id), teams: roster, now: now())
        load(s, announce: false)
        persist()
        store.setActive(s.id)
        resumeOffer = nil
    }

    /// Same settings and teams, fresh questions, scores back to zero.
    func playAgain() {
        if let s = session {
            settings = s.settings
            roster = s.teams.map { Team(name: $0.name) }
            saveRoster()
        }
        startGame()
    }

    func startMatch() {
        guard !game.isEmpty, var s = session else { return }
        s.phase = .playing
        s.index = 0
        session = s
        presentSlide()
        screen = .game
    }

    var current: Question? { game.indices.contains(index) ? game[index] : nil }
    var nextQuestion: Question? { game.indices.contains(index + 1) ? game[index + 1] : nil }
    var index: Int { session?.index ?? 0 }
    var revealed: Bool { session?.revealed ?? false }
    var isFirst: Bool { index == 0 }
    var isLast: Bool { index == game.count - 1 }
    var teams: [Team] { session?.teams ?? [] }
    var timerSeconds: Int { session?.settings.timerSeconds ?? settings.timerSeconds }

    /// Every time a slide appears the answer starts hidden and the timer sits full and paused.
    private func presentSlide() {
        session?.revealed = false
        timerStartedAt = nil
        if let q = current {
            history.markPlayed(q.id)
            historyVersion += 1
        }
        persist()
    }

    func startTimer() {
        guard screen == .game || screen == .tiebreaker else { return }
        timerStartedAt = now()
    }

    /// Seconds left on the countdown at `date`; full while paused.
    func timeRemaining(at date: Date) -> Double {
        let total = Double(timerSeconds)
        guard let start = timerStartedAt else { return total }
        return max(0, total - date.timeIntervalSince(start))
    }

    /// When time ran out, if it has. The border flashes from this moment until the answer is shown or the slide changes.
    func timeUpAt(_ date: Date) -> Date? {
        guard let start = timerStartedAt else { return nil }
        let end = start.addingTimeInterval(Double(timerSeconds))
        return date >= end ? end : nil
    }

    func reveal() {
        guard screen == .game, session != nil else { return }
        session?.revealed = true
        persist()
    }

    func next() {
        guard screen == .game else { return }
        lockCurrent()
        if index + 1 >= game.count {
            finishQuestions()
        } else {
            session?.index += 1
            presentSlide()
        }
    }

    func previous() {
        guard screen == .game, index > 0 else { return }
        lockCurrent()
        session?.index -= 1
        presentSlide()
    }

    /// Goes straight to question `number` (1-based), answer hidden as usual.
    func jump(to number: Int) {
        guard screen == .game, number >= 1, number <= game.count, number - 1 != index else { return }
        lockCurrent()
        session?.index = number - 1
        presentSlide()
    }

    private func lockCurrent() {
        if let q = current { session?.locked.insert(q.id) }
    }

    func reviewLast() {
        guard !game.isEmpty, session != nil else { return }
        session?.phase = .playing
        session?.finishedAt = nil
        session?.index = game.count - 1
        presentSlide()
        screen = .game
        store.setActive(session?.id)
    }

    // MARK: Scoring

    var canAward: Bool {
        guard screen == .game, revealed, let q = current, let s = session else { return false }
        return !s.locked.contains(q.id)
    }

    func isAwarded(_ teamID: UUID) -> Bool {
        guard let q = current else { return false }
        return session?.isAwarded(teamID, question: q.id) ?? false
    }

    /// After Show Answer, tap a team that got it right; tap again to undo. Moving on locks it in.
    func toggleAward(_ teamID: UUID) {
        guard canAward, let q = current, var s = session else { return }
        var ids = s.awards[q.id] ?? []
        if let i = ids.firstIndex(of: teamID) { ids.remove(at: i) } else { ids.append(teamID) }
        s.awards[q.id] = ids.isEmpty ? nil : ids
        session = s
        persist()
    }

    func adjust(_ teamID: UUID, by delta: Int) {
        guard var s = session else { return }
        s.adjustments[teamID, default: 0] += delta
        if s.adjustments[teamID] == 0 { s.adjustments[teamID] = nil }
        session = s
        persist()
    }

    func addTeamToGame(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, session != nil else { return }
        session?.teams.append(Team(name: trimmed))
        persist()
    }

    func renameGameTeam(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = session?.teams.firstIndex(where: { $0.id == id }) else { return }
        session?.teams[i].name = trimmed
        persist()
    }

    func points(for qid: String) -> Int {
        bank.question(id: qid)?.points ?? 0
    }

    func score(for teamID: UUID) -> Int {
        session?.score(for: teamID, points: points(for:)) ?? 0
    }

    var standings: [Standing] {
        session?.standings(points: points(for:)) ?? []
    }

    // MARK: Tiebreaker

    var tiebreak: TiebreakState? { session?.tiebreak }
    var currentTiebreaker: Tiebreaker? { tiebreak?.currentID.flatMap(bank.tiebreaker(id:)) }
    var tiebreakTeams: [Team] {
        guard let ids = tiebreak?.teamIDs else { return [] }
        return teams.filter { ids.contains($0.id) }
    }

    /// After the last question: a tiebreaker if two or more teams share first place, otherwise the wrap-up.
    func finishQuestions() {
        guard let s = session else { return }
        let tied = s.tiedForFirst(points: points(for:))
        if tied.count >= 2, !bank.tiebreakers.isEmpty, !(s.tiebreakWinner.map { id in tied.contains { $0.id == id } } ?? false) {
            beginTiebreak(tied)
        } else {
            finish()
        }
    }

    private func beginTiebreak(_ tied: [Team]) {
        session?.tiebreakWinner = nil
        session?.coWinners = false
        session?.tiebreak = TiebreakState(teamIDs: tied.map(\.id), questionIDs: [])
        serveTiebreaker()
    }

    private func serveTiebreaker() {
        guard var t = session?.tiebreak else { return }
        var rng = SystemRandomNumberGenerator()
        guard let q = GameBuilder.pickTiebreaker(bank: bank, avoiding: history.played, excluding: Set(t.questionIDs), rng: &rng) else {
            finish(); return
        }
        t.questionIDs.append(q.id)
        t.revealed = false
        session?.tiebreak = t
        session?.phase = .tiebreaker
        history.markPlayed(q.id)
        historyVersion += 1
        timerStartedAt = nil
        screen = .tiebreaker
        persist()
    }

    func revealTiebreaker() {
        guard screen == .tiebreaker else { return }
        session?.tiebreak?.revealed = true
        persist()
    }

    /// Host taps the team whose guess came closest.
    func awardTiebreaker(_ teamID: UUID) {
        guard screen == .tiebreaker, tiebreak?.revealed == true, tiebreak?.teamIDs.contains(teamID) == true else { return }
        session?.tiebreakWinner = teamID
        finish()
    }

    /// Same guess, or equally close: serve another one.
    func anotherTiebreaker() {
        guard screen == .tiebreaker else { return }
        serveTiebreaker()
    }

    func declareCoWinners() {
        guard session != nil else { return }
        session?.coWinners = true
        session?.tiebreakWinner = nil
        finish()
    }

    private func finish() {
        session?.phase = .finished
        session?.finishedAt = now()
        timerStartedAt = nil
        screen = .end
        persist()
        store.setActive(nil)
    }

    /// Winners for the wrap-up screen: the tiebreak winner, or everyone tied for first.
    var winners: [Team] {
        guard let s = session, s.hasTeams else { return [] }
        if let w = s.tiebreakWinner, let t = s.teams.first(where: { $0.id == w }) { return [t] }
        let rows = standings
        guard let top = rows.first?.score else { return [] }
        return rows.filter { $0.score == top }.map(\.team)
    }

    // MARK: Edit Game

    func editPreview(_ new: GameSettings) -> EditPreview {
        let remaining = max(0, game.count - index - 1)
        let shown = Set(game.prefix(index + 1).map(\.id))
        let pool: [Question]
        if new.random {
            pool = bank.categories.flatMap(\.questions)
        } else {
            pool = bank.categories.filter { new.selected.contains($0.name) }.flatMap(\.questions)
        }
        let candidates = pool.filter { !shown.contains($0.id) }
        _ = historyVersion
        // Questions coming up in this game aren't in history yet, so they count as unplayed.
        let unplayed = candidates.filter { !history.contains($0.id) }.count
        return EditPreview(remaining: remaining, unplayed: unplayed, available: candidates.count)
    }

    /// Applies new settings from the next question on. Questions already shown stay put.
    func applyEdit(_ new: GameSettings) {
        guard var s = session else { return }
        let old = s.settings
        var updated = new
        updated.questionCount = old.questionCount
        s.settings = updated
        if updated.picksDifferently(from: old) {
            let keep = Array(game.prefix(index + 1))
            let remaining = max(0, game.count - keep.count)
            var rule = updated
            rule.questionCount = remaining
            var rng = SystemRandomNumberGenerator()
            let fresh = remaining == 0 ? [] : GameBuilder.build(
                bank: bank, settings: rule,
                avoiding: history.played,
                excluding: Set(keep.map(\.id)),
                alongside: keep,
                rng: &rng)
            game = keep + fresh
            s.questionIDs = game.map(\.id)
            s.settings.questionCount = game.count
        }
        session = s
        settings = s.settings
        persist()
    }

    // MARK: Saved games

    var unfinishedGames: [GameSession] { _ = savedVersion; return store.unfinished }
    var finishedGames: [GameSession] { _ = savedVersion; return store.finished }
    var hasSavedGames: Bool { _ = savedVersion; return !store.sessions.isEmpty }

    /// Loads a saved game where it stopped: answer hidden, timer full and paused.
    func resume(_ id: UUID) {
        guard let saved = store.session(id: id), !saved.isFinished else { return }
        load(saved, announce: true)
        store.setActive(saved.id)
        resumeOffer = nil
    }

    private func load(_ s: GameSession, announce: Bool) {
        var s = s
        game = s.questionIDs.compactMap(bank.question(id:))
        if game.count != s.questionIDs.count { s.questionIDs = game.map(\.id) }
        s.index = min(s.index, max(0, game.count - 1))
        s.revealed = false
        s.tiebreak?.revealed = false
        session = s
        settings = s.settings
        timerStartedAt = nil
        switch s.phase {
        case .splash: screen = .splash
        case .playing: screen = game.isEmpty ? .setup : .game
        case .tiebreaker: screen = currentTiebreaker == nil ? .game : .tiebreaker
        case .finished: screen = .end
        }
        savedVersion += 1
    }

    /// "Pause & save": stop for now and come back to it later from Saved Games.
    func pauseAndSave() {
        persist()
        store.setActive(nil)
        closeSession()
    }

    /// Back to setup from the splash screen, before anything was shown: nothing worth keeping.
    func cancelBeforeStart() {
        if let s = session, s.phase == .splash { store.delete(s.id) }
        closeSession()
    }

    /// From the wrap-up screen.
    func newGameSetup() {
        closeSession()
    }

    private func closeSession() {
        session = nil
        game = []
        timerStartedAt = nil
        showScoresOnTV = false
        screen = .setup
        savedVersion += 1
    }

    func dismissResumeOffer() { resumeOffer = nil }

    func deleteSaved(_ id: UUID) {
        store.delete(id)
        if resumeOffer?.id == id { resumeOffer = nil }
        savedVersion += 1
    }

    func renameSaved(_ id: UUID, to name: String) {
        store.rename(id, to: name)
        if session?.id == id, let saved = store.session(id: id) { session?.name = saved.name }
        savedVersion += 1
    }

    func renameCurrent(_ name: String) {
        guard let id = session?.id else { return }
        renameSaved(id, to: name)
    }

    /// Saves after every tap so a restart, dead battery or crash loses nothing.
    private func persist() {
        guard var s = session else { return }
        s.lastPlayedAt = now()
        session = s
        store.upsert(s)
        savedVersion += 1
    }

    // MARK: Play history

    var totalQuestions: Int { bank.totalQuestions }

    /// Unplayed questions in the selected categories (or the whole bank for a random mix).
    var unplayedInSelection: Int {
        _ = historyVersion
        let cats = settings.random ? bank.categories : selectedCategories
        return cats.reduce(0) { sum, cat in
            sum + cat.questions.filter { !history.contains($0.id) }.count
        }
    }

    var playedCount: Int {
        _ = historyVersion
        return history.played.count
    }

    func resetHistory() {
        history.reset()
        usedLastGame = []
        historyVersion += 1
    }

    // MARK: Screenshot / demo support (used by CI to capture screens)

    func applyDemo(_ name: String) {
        resetHistory()
        selectAll()
        settings.questionCount = 20
        let demoTeams = ["Quizzly Bears", "Les Quizérables", "Trivia Newton-John", "The Know-It-Ales"]
        demoPanel = ["scores", "saved", "room", "teams"].contains(name) ? name : nil
        if ["splash", "scores", "host", "room", "teams", "answer", "end", "tiebreaker"].contains(name) {
            roster = demoTeams.map { Team(name: $0) }
        }
        if name == "teams" || name == "setup" || name == "saved" {
            if name == "saved" {
                roster = demoTeams.map { Team(name: $0) }
                startGame(); startMatch()
                for i in 0..<11 {
                    reveal()
                    for (j, t) in teams.enumerated() where j <= (i * 5) % 4 { toggleAward(t.id) }
                    next()
                }
                renameCurrent("Tuesday league at the Brew Pub, week 3")
                pauseAndSave()
            }
            screen = .setup
            return
        }
        startGame()
        switch name {
        case "splash": break
        case "game": startMatch()
        case "timeup": startMatch(); timerStartedAt = now().addingTimeInterval(-Double(timerSeconds) - 0.5)
        case "answer", "host", "room":
            startMatch()
            for i in 0..<6 {
                reveal()
                for (j, t) in teams.enumerated() where (i + j) % 3 != 0 { toggleAward(t.id) }
                next()
            }
            reveal()
            toggleAward(teams[0].id)
            if name == "host" { externalDisplayConnected = true }
            if name == "room" { session?.revealed = false; startTimer() }
        case "scores":
            startMatch()
            for i in 0..<9 {
                reveal()
                for (j, t) in teams.enumerated() where j <= (i * 3) % 4 { toggleAward(t.id) }
                next()
            }
        case "tiebreaker":
            settings.questionCount = 2
            startGame(); startMatch()
            reveal(); toggleAward(teams[0].id); toggleAward(teams[1].id)
            next(); next()
        case "end":
            startMatch()
            for (i, _) in game.enumerated() {
                reveal()
                for (j, t) in teams.enumerated() where (i * 7 + j * 3) % 4 != 0 { toggleAward(t.id) }
                if i == game.count - 1, let leader = standings.first { adjust(leader.team.id, by: 1) }
                next()
            }
        default: screen = .setup
        }
    }
}
