import XCTest
#if SWIFT_PACKAGE
@testable import Engine
#else
@testable import TriviaNight
#endif

enum TestSupport {
    static let bank: QuestionBank = {
        #if SWIFT_PACKAGE
        return QuestionBank.loadBundled(Bundle.module)
        #else
        return QuestionBank.loadBundled(Bundle(for: AppModel.self))
        #endif
    }()
}

/// A clock the tests can move forward.
final class TestClock {
    var date = Date(timeIntervalSince1970: 1_800_000_000)
    func advance(_ seconds: TimeInterval) { date = date.addingTimeInterval(seconds) }
}

final class HostModeTests: XCTestCase {
    private let bank = TestSupport.bank

    private func makeModel(store: SavedGamesStore = SavedGamesStore(url: nil), clock: TestClock = TestClock()) -> AppModel {
        AppModel(bank: bank, history: PlayHistory(url: nil), store: store, now: { clock.date })
    }

    private func withTeams(_ model: AppModel, _ names: [String] = ["Quizzly Bears", "Les Quizérables", "Trivia Newton-John"]) {
        for n in names { model.addRosterTeam(n) }
    }

    // MARK: Tiebreaker pool

    func testTiebreakerPoolIsLoadedWithUniqueIDs() {
        XCTAssertGreaterThanOrEqual(bank.tiebreakers.count, 200)
        let ids = bank.tiebreakers.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertTrue(ids.allSatisfy { $0.hasPrefix("t") && $0.count == 13 })
        XCTAssertTrue(bank.tiebreakers.allSatisfy { !$0.text.isEmpty && !$0.display.isEmpty })
        XCTAssertNil(bank.question(id: ids[0]), "tiebreakers stay out of regular play")
    }

    // MARK: Timer

    func testTimerWaitsForStartTimerAndResetsOnEverySlide() {
        let clock = TestClock()
        let model = makeModel(clock: clock)
        model.settings.timerSeconds = 30
        model.startGame(); model.startMatch()
        clock.advance(100)
        XCTAssertEqual(model.timeRemaining(at: clock.date), 30, "full and paused until Start Timer")
        XCTAssertNil(model.timeUpAt(clock.date))
        model.startTimer()
        clock.advance(12)
        XCTAssertEqual(model.timeRemaining(at: clock.date), 18, accuracy: 0.001)
        clock.advance(20)
        XCTAssertEqual(model.timeRemaining(at: clock.date), 0)
        XCTAssertNotNil(model.timeUpAt(clock.date), "time's up: the border flashes")
        model.next()
        XCTAssertEqual(model.timeRemaining(at: clock.date), 30, "next slide: full and paused again")
        XCTAssertNil(model.timeUpAt(clock.date))
        model.startTimer(); model.previous()
        XCTAssertNil(model.timerStartedAt, "previous also resets")
    }

    // MARK: Jump

    func testJumpGoesToTheQuestionWithTheAnswerHidden() {
        let model = makeModel()
        model.settings.questionCount = 10
        model.startGame(); model.startMatch()
        model.reveal(); model.startTimer()
        model.jump(to: 6)
        XCTAssertEqual(model.index, 5)
        XCTAssertFalse(model.revealed)
        XCTAssertNil(model.timerStartedAt)
        XCTAssertEqual(model.playedCount, 2, "only questions actually shown count as played")
        model.jump(to: 0); model.jump(to: 11)
        XCTAssertEqual(model.index, 5, "out-of-range numbers are ignored")
    }

    // MARK: Random

    func testRandomMixSpreadsCategoriesAndAvoidsPlayed() {
        var rng = SeededRNG(seed: 11)
        let played = Set(bank.categories.flatMap { $0.questions.prefix(100).map(\.id) })
        let game = GameBuilder.buildRandom(bank: bank, count: 60, avoiding: played, rng: &rng)
        XCTAssertEqual(game.count, 60)
        XCTAssertEqual(Set(game.map(\.id)).count, 60)
        XCTAssertTrue(game.allSatisfy { !played.contains($0.id) })
        for i in 1..<game.count {
            let window = game[max(0, i - 5)..<i].map(\.category)
            XCTAssertFalse(window.contains(game[i].category), "no category repeats within five")
        }
    }

    func testRandomDifficultyIsBellShaped() {
        var rng = SeededRNG(seed: 5)
        var low = 0, mid = 0, high = 0
        for _ in 0..<10_000 {
            switch GameBuilder.randomDifficulty(using: &rng) {
            case 1...3: low += 1
            case 4...7: mid += 1
            default: high += 1
            }
        }
        XCTAssertEqual(Double(low) / 10_000, 0.15, accuracy: 0.02)
        XCTAssertEqual(Double(mid) / 10_000, 0.60, accuracy: 0.02)
        XCTAssertEqual(Double(high) / 10_000, 0.25, accuracy: 0.02)
    }

    func testRandomIgnoresCategorySelection() {
        let model = makeModel()
        model.clearAll()
        XCTAssertFalse(model.canStart)
        model.setRandom(true)
        XCTAssertTrue(model.canStart)
        model.setQuestionCount(30)
        model.startGame()
        XCTAssertEqual(model.game.count, 30)
        XCTAssertGreaterThan(Set(model.game.map(\.category)).count, 5)
    }

    // MARK: Edit Game

    func testEditGameKeepsShownQuestionsAndRebuildsTheRest() {
        let model = makeModel()
        model.settings.selected = ["History"]
        model.settings.questionCount = 10
        model.startGame(); model.startMatch()
        model.next(); model.next()                       // on question 3
        let shown = Array(model.game.prefix(3))
        var s = model.settings
        s.selected = ["Music"]
        s.difficulty = 9
        s.timerSeconds = 60
        model.applyEdit(s)
        XCTAssertEqual(Array(model.game.prefix(3)), shown, "played questions stay put")
        XCTAssertEqual(model.game.count, 10)
        XCTAssertTrue(model.game.dropFirst(3).allSatisfy { $0.category == "Music" && $0.difficulty >= 8 })
        XCTAssertEqual(model.timerSeconds, 60)
        XCTAssertEqual(model.index, 2)
        XCTAssertEqual(model.session?.questionIDs, model.game.map(\.id), "saved game follows the edit")
    }

    func testEditingOnlyTheTimerKeepsTheQuestions() {
        let model = makeModel()
        model.settings.questionCount = 8
        model.startGame(); model.startMatch()
        let before = model.game
        var s = model.settings
        s.timerSeconds = 90
        model.applyEdit(s)
        XCTAssertEqual(model.game, before)
        XCTAssertEqual(model.timerSeconds, 90)
    }

    func testEditPreviewWarnsWhenTheMixIsTooSmall() {
        let small = QuestionBank(categories: bank.categories.map {
            Category(name: $0.name, icon: $0.icon, questions: Array($0.questions.prefix(5)))
        })
        let model = AppModel(bank: small, history: PlayHistory(url: nil), store: SavedGamesStore(url: nil))
        model.selectAll()
        model.setQuestionCount(20)
        model.startGame(); model.startMatch()
        var s = model.settings
        s.selected = ["Sports"]
        let preview = model.editPreview(s)
        XCTAssertEqual(preview.remaining, 19)
        XCTAssertTrue(preview.willRepeat)
        model.applyEdit(s)
        XCTAssertLessThanOrEqual(model.game.count, 20)
        XCTAssertEqual(Set(model.game.map(\.id)).count, model.game.count, "never the same question twice in one game")
    }

    // MARK: Scorekeeper

    func testPointsEqualDifficultyAndAwardsLockWhenMovingOn() {
        let model = makeModel()
        withTeams(model)
        model.settings.questionCount = 5
        model.startGame(); model.startMatch()
        let bears = model.teams[0].id, quiz = model.teams[1].id
        model.toggleAward(bears)
        XCTAssertEqual(model.score(for: bears), 0, "can't award before Show Answer")
        model.reveal()
        model.toggleAward(bears); model.toggleAward(quiz)
        let p1 = model.current!.difficulty
        XCTAssertEqual(model.score(for: bears), p1)
        model.toggleAward(quiz)
        XCTAssertEqual(model.score(for: quiz), 0, "tap again to undo")
        model.next()
        model.previous(); model.reveal()
        XCTAssertFalse(model.canAward, "moving on locked it in")
        model.toggleAward(quiz)
        XCTAssertEqual(model.score(for: quiz), 0)
        model.adjust(quiz, by: 3)
        model.adjust(quiz, by: -1)
        XCTAssertEqual(model.score(for: quiz), 2, "manual corrections")
    }

    func testStandingsShareRanksOnTies() {
        let model = makeModel()
        withTeams(model)
        model.startGame(); model.startMatch()
        let t = model.teams
        model.adjust(t[0].id, by: 10)
        model.adjust(t[1].id, by: 12)
        model.adjust(t[2].id, by: 10)
        let rows = model.standings
        XCTAssertEqual(rows.map(\.team.name), ["Les Quizérables", "Quizzly Bears", "Trivia Newton-John"])
        XCTAssertEqual(rows.map(\.rank), [1, 2, 2])
    }

    func testTeamsCanBeAddedMidGame() {
        let model = makeModel()
        withTeams(model, ["A"])
        model.startGame(); model.startMatch()
        model.addTeamToGame("Latecomers")
        XCTAssertEqual(model.teams.map(\.name), ["A", "Latecomers"])
        XCTAssertEqual(model.roster.map(\.name), ["A"], "the saved roster isn't changed by a mid-game add")
    }

    func testRosterIsSavedOnTheDevice() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let model = makeModel(store: SavedGamesStore(url: url))
        withTeams(model, ["A", "B", "C"])
        model.moveRosterTeams(from: IndexSet(integer: 2), to: 0)
        model.renameRosterTeam(model.roster[1].id, to: "Alpha")
        model.removeRosterTeam(model.roster[2].id)
        XCTAssertEqual(makeModel(store: SavedGamesStore(url: url)).roster.map(\.name), ["C", "Alpha"])
    }

    // MARK: Tiebreaker

    func testTieForFirstGoesToATiebreakerAndClosestWins() {
        let model = makeModel()
        withTeams(model)
        model.settings.questionCount = 2
        model.startGame(); model.startMatch()
        let a = model.teams[0].id, b = model.teams[1].id, c = model.teams[2].id
        model.reveal(); model.toggleAward(a); model.toggleAward(b)
        model.next(); model.next()
        XCTAssertEqual(model.screen, .tiebreaker)
        XCTAssertEqual(Set(model.tiebreakTeams.map(\.id)), [a, b], "only the teams tied for first")
        XCTAssertNotNil(model.currentTiebreaker)
        model.awardTiebreaker(a)
        XCTAssertEqual(model.screen, .tiebreaker, "host reveals the answer first")
        model.revealTiebreaker()
        model.awardTiebreaker(c)
        XCTAssertEqual(model.screen, .tiebreaker, "only tied teams can win it")
        let first = model.currentTiebreaker!.id
        model.anotherTiebreaker()
        XCTAssertNotEqual(model.currentTiebreaker!.id, first, "still tied: a new number question")
        XCTAssertFalse(model.tiebreak!.revealed)
        model.revealTiebreaker()
        model.awardTiebreaker(b)
        XCTAssertEqual(model.screen, .end)
        XCTAssertEqual(model.winners.map(\.id), [b])
        XCTAssertEqual(model.standings.first?.team.id, b)
        XCTAssertEqual(model.standings.map(\.rank).prefix(2), [1, 2])
        XCTAssertTrue(model.history.contains(first), "tiebreakers follow the no-repeat rule")
    }

    func testCoWinnersSkipTheTiebreaker() {
        let model = makeModel()
        withTeams(model, ["A", "B"])
        model.settings.questionCount = 1
        model.startGame(); model.startMatch()
        model.next()
        XCTAssertEqual(model.screen, .tiebreaker, "0–0 is still a tie")
        model.declareCoWinners()
        XCTAssertEqual(model.screen, .end)
        XCTAssertEqual(model.winners.count, 2)
    }

    func testNoTiebreakerWithoutATieOrWithoutTeams() {
        let model = makeModel()
        withTeams(model, ["A", "B"])
        model.settings.questionCount = 1
        model.startGame(); model.startMatch()
        model.reveal(); model.toggleAward(model.teams[0].id)
        model.next()
        XCTAssertEqual(model.screen, .end)
        let solo = makeModel()
        solo.settings.questionCount = 1
        solo.startGame(); solo.startMatch(); solo.next()
        XCTAssertEqual(solo.screen, .end)
        XCTAssertTrue(solo.winners.isEmpty)
    }

    // MARK: Saved games

    func testGameAutoSavesAndResumesWhereItStopped() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let model = makeModel(store: SavedGamesStore(url: url))
        withTeams(model, ["A", "B"])
        model.settings.questionCount = 12
        model.settings.timerSeconds = 45
        model.startGame(); model.startMatch()
        for _ in 0..<4 { model.reveal(); model.toggleAward(model.teams[0].id); model.next() }
        model.reveal(); model.startTimer()
        let ids = model.game.map(\.id)
        let scoreA = model.score(for: model.teams[0].id)

        // App killed here. Next launch:
        let relaunched = makeModel(store: SavedGamesStore(url: url))
        let offer = try XCTUnwrap(relaunched.resumeOffer, "Resume game? card")
        relaunched.resume(offer.id)
        XCTAssertEqual(relaunched.screen, .game)
        XCTAssertEqual(relaunched.index, 4)
        XCTAssertFalse(relaunched.revealed, "lands with the answer hidden")
        XCTAssertNil(relaunched.timerStartedAt, "timer full and paused")
        XCTAssertEqual(relaunched.game.map(\.id), ids, "the exact questions, in order")
        XCTAssertEqual(relaunched.timerSeconds, 45)
        XCTAssertEqual(relaunched.score(for: relaunched.teams[0].id), scoreA)
        XCTAssertNil(relaunched.resumeOffer)
    }

    func testPauseAndSaveThenLoadFromTheList() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let model = makeModel(store: SavedGamesStore(url: url))
        model.startGame(); model.startMatch(); model.next(); model.next()
        model.renameCurrent("Tuesday league at the Brew Pub, week 3")
        model.pauseAndSave()
        XCTAssertEqual(model.screen, .setup)
        XCTAssertNil(model.session)

        let later = makeModel(store: SavedGamesStore(url: url))
        XCTAssertNil(later.resumeOffer, "paused on purpose: no Resume card, it waits in Saved Games")
        let saved = try XCTUnwrap(later.unfinishedGames.first)
        XCTAssertEqual(saved.name, "Tuesday league at the Brew Pub, week 3")
        XCTAssertEqual(saved.index, 2)
        later.resume(saved.id)
        XCTAssertEqual(later.index, 2)
        XCTAssertEqual(later.screen, .game)
    }

    func testDefaultNameAndBackingOutBeforeStarting() {
        let clock = TestClock()
        let model = makeModel(clock: clock)
        model.startGame()
        XCTAssertEqual(model.session?.name, GameSession.defaultName(for: clock.date))
        XCTAssertEqual(model.unfinishedGames.count, 1)
        model.cancelBeforeStart()
        XCTAssertTrue(model.unfinishedGames.isEmpty, "nothing played, nothing saved")
    }

    func testFinishedGamesMoveToFinishedAndAreCapped() {
        let model = makeModel()
        model.settings.questionCount = 1
        for _ in 0..<(SavedGamesStore.finishedLimit + 3) {
            model.startGame(); model.startMatch(); model.next()
            XCTAssertEqual(model.screen, .end)
            model.newGameSetup()
        }
        XCTAssertEqual(model.finishedGames.count, SavedGamesStore.finishedLimit)
        XCTAssertTrue(model.unfinishedGames.isEmpty)
    }

    func testDeleteAndRenameSavedGames() {
        let model = makeModel()
        model.startGame(); model.startMatch(); model.pauseAndSave()
        let id = model.unfinishedGames[0].id
        model.renameSaved(id, to: "  Brew Pub  ")
        XCTAssertEqual(model.unfinishedGames[0].name, "Brew Pub")
        model.renameSaved(id, to: "   ")
        XCTAssertEqual(model.unfinishedGames[0].name, "Brew Pub", "blank names are ignored")
        model.deleteSaved(id)
        XCTAssertTrue(model.unfinishedGames.isEmpty)
    }

    func testPlayAgainKeepsTeamsAndResetsScores() {
        let model = makeModel()
        withTeams(model, ["A", "B"])
        model.settings.questionCount = 1
        model.startGame(); model.startMatch()
        model.reveal(); model.toggleAward(model.teams[0].id); model.next()
        let first = model.game.map(\.id)
        model.playAgain()
        XCTAssertEqual(model.screen, .splash)
        XCTAssertEqual(model.teams.map(\.name), ["A", "B"])
        XCTAssertEqual(model.standings.map(\.score), [0, 0])
        XCTAssertNotEqual(model.game.map(\.id), first)
        XCTAssertEqual(model.finishedGames.count, 1)
    }

    func testOldSavedSettingsStillDecode() throws {
        let json = #"{"selected":["History"],"questionCount":12,"difficulty":4,"advanced":false,"categoryDifficulty":{},"timerSeconds":30}"#
        let s = try JSONDecoder().decode(GameSettings.self, from: Data(json.utf8))
        XCTAssertEqual(s.questionCount, 12)
        XCTAssertFalse(s.random)
    }

    func testEveryScreenshotDemoBuilds() {
        let expected: [String: Screen] = ["setup": .setup, "teams": .setup, "saved": .setup, "splash": .splash,
                                          "game": .game, "timeup": .game, "answer": .game, "host": .game, "room": .game,
                                          "scores": .game, "tiebreaker": .tiebreaker, "end": .end]
        for (name, screen) in expected {
            let model = makeModel()
            model.applyDemo(name)
            XCTAssertEqual(model.screen, screen, name)
        }
        let saved = makeModel(); saved.applyDemo("saved")
        XCTAssertEqual(saved.unfinishedGames.first?.index, 11)
        let clock = TestClock()
        let up = makeModel(clock: clock); up.applyDemo("timeup")
        XCTAssertNotNil(up.timeUpAt(clock.date))
    }

    // MARK: Clashes

    func testNormalizeMatchesTheImportScript() {
        XCTAssertEqual(Clash.normalize("  Gabriel García Márquez "), "gabriel garcia marquez")
        XCTAssertEqual(Clash.normalize("U.S. Route 66 — don’t"), "us route 66 dont")
        XCTAssertEqual(Clash.core("the giraffe"), "giraffe")
    }

    func testClashRules() {
        let hamlet = Question(id: "q1", category: "Literature", difficulty: 1, text: "Who wrote the play “Hamlet”?", answer: "William Shakespeare")
        let romeo = Question(id: "q2", category: "Literature", difficulty: 1, text: "Who wrote “Romeo and Juliet”?", answer: "William Shakespeare")
        let globe = Question(id: "q3", category: "History", difficulty: 4, text: "Which theater is linked to William Shakespeare?", answer: "The Globe")
        let mars = Question(id: "q4", category: "Science", difficulty: 2, text: "Which planet is called the Red Planet?", answer: "Mars")
        XCTAssertTrue(Clash.between(hamlet, romeo), "same answer")
        XCTAssertTrue(Clash.between(hamlet, globe), "the Globe question gives away Shakespeare")
        XCTAssertFalse(Clash.between(hamlet, mars))
    }

    func testGamesAvoidClashingQuestions() {
        for seed in 1...20 {
            var rng = SeededRNG(seed: UInt64(seed))
            var s = GameSettings()
            s.selected = Set(bank.categories.map(\.name))
            s.questionCount = 60
            let game = GameBuilder.build(bank: bank, settings: s, rng: &rng)
            XCTAssertEqual(game.count, 60)
            for (i, q) in game.enumerated() {
                XCTAssertFalse(Clash.any(q, in: Array(game[(i + 1)...])), "seed \(seed): \(q.text)")
            }
            let random = GameBuilder.buildRandom(bank: bank, count: 40, rng: &rng)
            for (i, q) in random.enumerated() {
                XCTAssertFalse(Clash.any(q, in: Array(random[(i + 1)...])), "random seed \(seed): \(q.text)")
            }
        }
    }

    func testClashAvoidanceNeverCausesRepeats() {
        // Literature only, with everything but 30 questions already played: the 30 unplayed must all be used.
        var s = GameSettings()
        s.selected = ["Literature"]
        s.questionCount = 30
        let lit = bank.category(named: "Literature")!.questions
        let played = Set(lit.dropFirst(30).map(\.id))
        var rng = SeededRNG(seed: 4)
        let game = GameBuilder.build(bank: bank, settings: s, avoiding: played, rng: &rng)
        XCTAssertEqual(Set(game.map(\.id)), Set(lit.prefix(30).map(\.id)))
    }

    func testTrackerAgreesWithThePairwiseRule() {
        let qs = Array(bank.categories.flatMap(\.questions).prefix(600))
        var rng = SeededRNG(seed: 2)
        for _ in 0..<300 {
            let placed = (0..<15).map { _ in qs.randomElement(using: &rng)! }
            let q = qs.randomElement(using: &rng)!
            var tracker = ClashTracker(placed.filter { $0.id != q.id })
            XCTAssertEqual(tracker.clashes(q), Clash.any(q, in: placed.filter { $0.id != q.id }), q.text)
        }
    }

    func testWholeBankGameBuildsQuickly() {
        var s = GameSettings()
        s.selected = Set(bank.categories.map(\.name))
        s.questionCount = bank.totalQuestions
        var rng = SeededRNG(seed: 8)
        let start = Date()
        let game = GameBuilder.build(bank: bank, settings: s, rng: &rng)
        XCTAssertEqual(game.count, bank.totalQuestions)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }
}
