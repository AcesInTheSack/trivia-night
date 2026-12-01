import Foundation
import Observation

enum Screen: Equatable {
    case setup, splash, game, scorecard, tiebreaker, end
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

    /// Built-in questions plus the host's own, merged by category.
    private(set) var bank: QuestionBank
    let builtIn: QuestionBank
    let history: PlayHistory
    let store: SavedGamesStore
    let customStore: CustomQuestionStore
    var settings = GameSettings()
    var screen: Screen = .setup

    /// Teams for the next game: the current venue's regulars (or the no-venue list).
    var roster: [Team] {
        _ = savedVersion
        return store.roster.map { Team(id: $0.id, name: $0.name) }
    }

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
         customStore: CustomQuestionStore = CustomQuestionStore(),
         now: @escaping () -> Date = Date.init) {
        self.builtIn = bank
        self.bank = bank.merging(customStore.questions)
        self.history = history
        self.store = store
        self.customStore = customStore
        self.now = now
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

    // MARK: Venues and teams (setup)

    var venues: [Venue] { _ = savedVersion; return store.venues }
    var currentVenue: Venue? { _ = savedVersion; return store.currentVenue }

    func addVenue(_ name: String) {
        store.addVenue(name)
        savedVersion += 1
    }

    func selectVenue(_ id: UUID?) {
        store.selectVenue(id)
        savedVersion += 1
    }

    func renameVenue(_ id: UUID, to name: String) {
        store.renameVenue(id, to: name)
        savedVersion += 1
    }

    func deleteVenue(_ id: UUID) {
        store.deleteVenue(id)
        savedVersion += 1
    }

    /// Adds a team to tonight's list. A name that matches a team already played anywhere
    /// (ignoring case) reuses that team, so its history carries over.
    func addRosterTeam(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        addKnownTeamToRoster(store.team(named: trimmed).id)
    }

    func addKnownTeamToRoster(_ id: UUID) {
        var ids = roster.map(\.id)
        guard !ids.contains(id), store.knownTeam(id) != nil else { return }
        ids.append(id)
        store.setRosterIDs(ids)
        savedVersion += 1
    }

    /// Teams played before, anywhere, whose names match what the host is typing, most recent first.
    func teamSuggestions(for text: String) -> [TeamSuggestion] {
        _ = savedVersion
        let key = SavedGamesStore.nameKey(text)
        guard key.count >= 2 else { return [] }
        let onList = Set(roster.map(\.id))
        let matches = store.knownTeams.filter { t in
            let n = SavedGamesStore.nameKey(t.name)
            return !onList.contains(t.id) && (n.hasPrefix(key) || n.contains(" " + key) || (key.count >= 3 && n.contains(key)))
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d"
        return matches
            .sorted { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }
            .prefix(5)
            .map { t in
                let detail: String
                if let d = t.lastPlayedAt {
                    detail = "Last played " + (t.lastVenueName.map { "at \($0), " } ?? "") + f.string(from: d)
                } else {
                    detail = "Saved team, not played yet"
                }
                return TeamSuggestion(team: t, detail: detail)
            }
    }

    func renameRosterTeam(_ id: UUID, to name: String) {
        store.renameTeam(id, to: name)
        savedVersion += 1
    }

    func removeRosterTeam(_ id: UUID) {
        store.setRosterIDs(roster.map(\.id).filter { $0 != id })
        savedVersion += 1
    }

    func moveRosterTeams(from source: IndexSet, to destination: Int) {
        // Same behavior as Array.move(fromOffsets:toOffset:), without needing SwiftUI here.
        let list = roster
        let moving = source.sorted().map { list[$0] }
        var rest = list.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        let insertAt = destination - source.filter { $0 < destination }.count
        rest.insert(contentsOf: moving, at: max(0, min(insertAt, rest.count)))
        store.setRosterIDs(rest.map(\.id))
        savedVersion += 1
    }

    func clearRoster() {
        store.setRosterIDs([])
        savedVersion += 1
    }

    // MARK: Host mode

    /// Host chose to show the full screen on the TV even when it could have its own picture.
    var preferMirror: Bool {
        get { _ = savedVersion; return store.preferMirror }
        set { store.setPreferMirror(newValue); savedVersion += 1 }
    }

    /// The device is the private host screen: a TV has its own window and the host didn't choose mirroring.
    var hostScreenActive: Bool { externalDisplayConnected && !preferMirror }

    // MARK: Game flow

    func startGame() {
        var rng = SystemRandomNumberGenerator()
        // Skip anything ever shown before, plus last game's picks (in case some weren't reached).
        let avoid = history.played.union(usedLastGame)
        let picked = GameBuilder.build(bank: bank, settings: settings, avoiding: avoid, rng: &rng)
        usedLastGame = Set(picked.map(\.id))
        var s = GameSession(settings: settings, questionIDs: picked.map(\.id), teams: roster, now: now())
        s.venueID = currentVenue?.id
        s.venueName = currentVenue?.name
        load(s, announce: false)
        persist()
        store.setActive(s.id)
        resumeOffer = nil
    }

    /// Same settings and teams, fresh questions, scores back to zero.
    func playAgain() {
        if let s = session {
            settings = s.settings
            if s.venueID != currentVenue?.id { store.selectVenue(s.venueID) }
            store.setRosterIDs(s.teams.map { store.team(named: $0.name).id })
            savedVersion += 1
        }
        startGame()
    }

    func startMatch() {
        guard !game.isEmpty, var s = session else { return }
        s.phase = .playing
        s.index = 0
        session = s
        store.markPlayed(s.teams.map(\.id), venueName: s.venueName, at: now())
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
        if index == currentRoundRange.upperBound - 1 && scorecardAtRoundEnd {
            beginGrading(round: currentRound)
        } else if index + 1 >= game.count {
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

    // MARK: Rounds and the scorecard

    private var roundLength: Int {
        let n = session?.settings.roundLength ?? settings.roundLength
        return n > 0 ? n : max(1, game.count)
    }

    /// Question index ranges for each round.
    var rounds: [Range<Int>] {
        guard !game.isEmpty else { return [] }
        return stride(from: 0, to: game.count, by: roundLength).map { $0..<min($0 + roundLength, game.count) }
    }

    var currentRound: Int { min(index / roundLength, max(0, rounds.count - 1)) }
    var currentRoundRange: Range<Int> { rounds.indices.contains(currentRound) ? rounds[currentRound] : 0..<game.count }
    var showAnswers: Bool { session?.settings.showAnswers ?? settings.showAnswers }

    /// The scorecard comes up at each round's end when there are teams to grade,
    /// or when the slides hide answers (so the room still hears them).
    var scorecardAtRoundEnd: Bool { !teams.isEmpty || !showAnswers }

    var gradingRound: Int? { session?.gradingRound }

    /// Questions on the scorecard: the round's questions, or only those reached so far when the
    /// scorecard was opened from the menu partway through.
    var gradingQuestions: [Question] {
        guard let r = gradingRound, rounds.indices.contains(r) else { return [] }
        var range = rounds[r]
        if let back = session?.gradingReturnIndex, range.contains(back) {
            range = range.lowerBound..<(back + 1)
        } else if session?.gradingFinishes == true, range.contains(index) {
            range = range.lowerBound..<(index + 1)
        }
        return Array(game[range])
    }

    /// End of a round: the scorecard. The host reads the answers and checks off each team that got each one.
    func beginGrading(round: Int, returnTo returnIndex: Int? = nil, finishing: Bool = false) {
        guard session != nil, rounds.indices.contains(round) else { return }
        session?.phase = .grading
        session?.gradingRound = round
        session?.gradingReturnIndex = returnIndex
        session?.gradingFinishes = finishing ? true : nil
        timerStartedAt = nil
        screen = .scorecard
        persist()
    }

    /// From the game menu: grade what's been played of the current round, then come back.
    func openScorecard() {
        guard screen == .game else { return }
        beginGrading(round: currentRound, returnTo: index)
    }

    func isGraded(_ teamID: UUID, _ qid: String) -> Bool {
        session?.isAwarded(teamID, question: qid) ?? false
    }

    func toggleGrade(_ teamID: UUID, _ qid: String) {
        guard screen == .scorecard, gradingQuestions.contains(where: { $0.id == qid }), var s = session,
              s.teams.contains(where: { $0.id == teamID }) else { return }
        var ids = s.awards[qid] ?? []
        if let i = ids.firstIndex(of: teamID) { ids.remove(at: i) } else { ids.append(teamID) }
        s.awards[qid] = ids.isEmpty ? nil : ids
        session = s
        persist()
    }

    /// Points a team earned on this scorecard.
    func roundScore(_ teamID: UUID) -> Int {
        gradingQuestions.filter { isGraded(teamID, $0.id) }.reduce(0) { $0 + $1.points }
    }

    /// Done grading: on to the next round, back to where the host was, or the wrap-up.
    func finishGrading() {
        guard screen == .scorecard, let s = session, let r = s.gradingRound else { return }
        let back = s.gradingReturnIndex
        let finishing = s.gradingFinishes == true
        session?.gradingRound = nil
        session?.gradingReturnIndex = nil
        session?.gradingFinishes = nil
        if finishing || (back == nil && r >= rounds.count - 1) {
            finishQuestions()
            return
        }
        let nextIndex = back ?? rounds[r + 1].lowerBound
        session?.phase = .playing
        session?.index = nextIndex
        presentSlide()
        screen = .game
    }

    /// "Finish game now": grade what's been played of this round first, when there's anything to grade.
    func finishGameNow() {
        guard screen == .game else { finishQuestions(); return }
        lockCurrent()
        if scorecardAtRoundEnd {
            beginGrading(round: currentRound, finishing: true)
        } else {
            finishQuestions()
        }
    }

    // MARK: Scoring

    func adjust(_ teamID: UUID, by delta: Int) {
        guard var s = session else { return }
        s.adjustments[teamID, default: 0] += delta
        if s.adjustments[teamID] == 0 { s.adjustments[teamID] = nil }
        session = s
        persist()
    }

    func addTeamToGame(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let s = session else { return }
        let known = store.team(named: trimmed)
        guard !s.teams.contains(where: { $0.id == known.id }) else { return }
        session?.teams.append(Team(id: known.id, name: known.name))
        store.markPlayed([known.id], venueName: s.venueName, at: now())
        persist()
    }

    func renameGameTeam(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = session?.teams.firstIndex(where: { $0.id == id }) else { return }
        session?.teams[i].name = trimmed
        store.renameTeam(id, to: trimmed)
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
        updated.roundLength = old.roundLength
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
        case .grading: screen = game.isEmpty ? .setup : .scorecard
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

    // MARK: Your questions

    var customQuestions: [CustomQuestion] { _ = customVersion; return customStore.questions }
    private(set) var customVersion = 0

    func previewImport(_ text: String) -> ImportPreview {
        let existing = Set(bank.categories.flatMap(\.questions).map { Clash.normalize($0.text) })
        return QuestionImporter.preview(text, existingTexts: existing, now: now())
    }

    /// Saves the previewed questions and selects their categories for the next game.
    func commitImport(_ preview: ImportPreview) {
        guard !preview.questions.isEmpty else { return }
        customStore.add(preview.questions)
        rebuildBank()
        if !settings.random { settings.selected.formUnion(preview.categories) }
        clampCount()
    }

    /// Adds a question, or replaces one when `replacing` is its old ID.
    func saveCustomQuestion(_ q: CustomQuestion, replacing oldID: String? = nil) {
        guard !q.text.isEmpty, !q.answer.isEmpty else { return }
        if let oldID { customStore.replace(oldID, with: q) } else { customStore.add([q]) }
        rebuildBank()
        if !settings.random { settings.selected.insert(q.category) }
        clampCount()
    }

    func deleteCustomQuestions(_ ids: Set<String>) {
        customStore.delete(ids)
        rebuildBank()
        let names = Set(bank.categories.map(\.name))
        settings.selected = settings.selected.filter { names.contains($0) }
        clampCount()
    }

    /// Category names the host's questions use, for the add/edit form.
    var customCategoryNames: [String] {
        _ = customVersion
        let mine = Set(customStore.questions.map(\.category))
        return Array(mine.union([CustomQuestion.defaultCategory])).sorted()
    }

    private func rebuildBank() {
        bank = builtIn.merging(customStore.questions)
        customVersion += 1
        historyVersion += 1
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

    /// Fills tonight's list with demo teams (in-memory store only).
    private func demoRoster(_ names: [String]) {
        clearRoster()
        for n in names { addRosterTeam(n) }
    }

    private func demoGrade(_ pattern: (Int, Int) -> Bool) {
        for (i, q) in gradingQuestions.enumerated() {
            for (j, t) in teams.enumerated() where pattern(i, j) { toggleGrade(t.id, q.id) }
        }
    }

    func applyDemo(_ name: String) {
        resetHistory()
        selectAll()
        settings.questionCount = 20
        settings.roundLength = 10
        let demoTeams = ["Quizzly Bears", "Les Quizérables", "Trivia Newton-John", "The Know-It-Ales"]
        demoPanel = ["saved", "room", "teams", "questions", "dashboard"].contains(name) ? name : nil

        // Two venues with history, so team suggestions have something to show.
        addVenue("Elks Lodge")
        demoRoster(["Harlem Globetrotters", "Quizzly Bears"])
        store.markPlayed(roster.map(\.id), venueName: "Elks Lodge", at: now().addingTimeInterval(-8 * 86_400))
        addVenue("Brew Pub")
        if name != "setup" { demoRoster(demoTeams) } else { clearRoster() }

        switch name {
        case "setup", "teams", "questions":
            if name == "questions" {
                let csv = QuestionImporter.template
                commitImport(previewImport(csv))
            }
            screen = .setup
            return
        case "saved":
            startGame(); startMatch()
            for _ in 0..<10 { next() }
            demoGrade { i, j in j <= (i * 5) % 4 }
            finishGrading()
            renameCurrent("Tuesday league at the Brew Pub, week 3")
            pauseAndSave()
            screen = .setup
            return
        default: break
        }
        startGame()
        switch name {
        case "splash": break
        case "game": startMatch()
        case "timeup": startMatch(); timerStartedAt = now().addingTimeInterval(-Double(timerSeconds) - 0.5)
        case "answer", "host", "room":
            startMatch()
            for _ in 0..<6 { next() }
            reveal()
            if name == "host" { externalDisplayConnected = true }
            if name == "room" { session?.revealed = false; startTimer() }
        case "scorecard", "dashboard":
            startMatch()
            for _ in 0..<10 { next() }
            demoGrade { i, j in j <= (i * 3) % 4 && (i + j) % 5 != 0 }
            if name == "dashboard" { finishGrading(); next(); next() }
        case "tiebreaker":
            settings.questionCount = 2
            startGame(); startMatch()
            next(); next()
            if let q = gradingQuestions.first { toggleGrade(teams[0].id, q.id); toggleGrade(teams[1].id, q.id) }
            finishGrading()
        case "end":
            startMatch()
            while screen == .game || screen == .scorecard {
                if screen == .scorecard {
                    demoGrade { i, j in (i * 7 + j * 3) % 4 != 0 }
                    if gradingRound == rounds.count - 1, let leader = standings.first { adjust(leader.team.id, by: 1) }
                    finishGrading()
                } else {
                    next()
                }
            }
        default: screen = .setup
        }
    }
}
