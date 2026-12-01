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

    private func makeModel(store: SavedGamesStore = SavedGamesStore(url: nil), clock: TestClock = TestClock(),
                           custom: CustomQuestionStore = CustomQuestionStore(url: nil)) -> AppModel {
        AppModel(bank: bank, history: PlayHistory(url: nil), store: store, customStore: custom, now: { clock.date })
    }

    /// Plays to the end of the current round, then checks off teams on the scorecard.
    private func playRound(_ model: AppModel, grade: (Int, Int) -> Bool = { _, _ in false }) {
        while model.screen == .game { model.next() }
        guard model.screen == .scorecard else { return }
        for (i, q) in model.gradingQuestions.enumerated() {
            for (j, t) in model.teams.enumerated() where grade(i, j) { model.toggleGrade(t.id, q.id) }
        }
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
        model.settings.roundLength = 0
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
        XCTAssertTrue(model.game.dropFirst(3).allSatisfy { $0.category == "Music" && $0.difficulty >= 7 })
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

    func testScorecardComesUpAtTheEndOfEachRound() {
        let model = makeModel()
        withTeams(model)
        model.settings.questionCount = 12
        model.settings.roundLength = 5
        model.startGame(); model.startMatch()
        XCTAssertEqual(model.rounds, [0..<5, 5..<10, 10..<12])
        for _ in 0..<4 { model.next() }
        XCTAssertEqual(model.screen, .game)
        model.next()
        XCTAssertEqual(model.screen, .scorecard, "round 1 over")
        XCTAssertEqual(model.gradingQuestions.map(\.id), Array(model.game[0..<5]).map(\.id))
        let bears = model.teams[0].id, quiz = model.teams[1].id
        let q1 = model.gradingQuestions[0], q2 = model.gradingQuestions[1]
        model.toggleGrade(bears, q1.id); model.toggleGrade(bears, q2.id); model.toggleGrade(quiz, q2.id)
        XCTAssertEqual(model.score(for: bears), q1.points + q2.points, "points equal difficulty")
        XCTAssertEqual(model.roundScore(quiz), q2.points)
        model.toggleGrade(quiz, q2.id)
        XCTAssertEqual(model.score(for: quiz), 0, "tap again to undo")
        model.toggleGrade(quiz, model.game[7].id)
        XCTAssertEqual(model.score(for: quiz), 0, "only this round's questions")
        model.finishGrading()
        XCTAssertEqual(model.screen, .game)
        XCTAssertEqual(model.index, 5, "next round starts")
        XCTAssertFalse(model.revealed)
        playRound(model); model.finishGrading()
        playRound(model)
        XCTAssertEqual(model.gradingQuestions.count, 2, "short last round")
        model.finishGrading()
        XCTAssertEqual(model.screen, .end, "no tie: straight to the wrap-up")
    }

    func testScorecardFromTheMenuReturnsToTheQuestion() {
        let model = makeModel()
        withTeams(model, ["A", "B"])
        model.settings.questionCount = 10
        model.settings.roundLength = 10
        model.startGame(); model.startMatch()
        for _ in 0..<3 { model.next() }
        model.openScorecard()
        XCTAssertEqual(model.gradingQuestions.count, 4, "questions reached so far")
        model.toggleGrade(model.teams[0].id, model.gradingQuestions[3].id)
        model.finishGrading()
        XCTAssertEqual(model.screen, .game)
        XCTAssertEqual(model.index, 3)
        XCTAssertEqual(model.score(for: model.teams[0].id), model.game[3].points)
    }

    func testNoScorecardWithoutTeamsUnlessAnswersAreHidden() {
        let plain = makeModel()
        plain.settings.questionCount = 3
        plain.startGame(); plain.startMatch()
        for _ in 0..<3 { plain.next() }
        XCTAssertEqual(plain.screen, .end)

        let hidden = makeModel()
        hidden.settings.questionCount = 3
        hidden.settings.showAnswers = false
        hidden.startGame(); hidden.startMatch()
        for _ in 0..<3 { hidden.next() }
        XCTAssertEqual(hidden.screen, .scorecard, "answers come out on the scorecard")
        hidden.finishGrading()
        XCTAssertEqual(hidden.screen, .end)
    }

    func testFinishNowGradesTheRoundSoFar() {
        let model = makeModel()
        withTeams(model, ["A", "B"])
        model.settings.questionCount = 20
        model.startGame(); model.startMatch()
        for _ in 0..<12 { if model.screen == .scorecard { model.finishGrading() } else { model.next() } }
        let at = model.index
        model.finishGameNow()
        XCTAssertEqual(model.screen, .scorecard)
        XCTAssertEqual(model.gradingQuestions.last?.id, model.game[at].id)
        model.toggleGrade(model.teams[0].id, model.gradingQuestions[0].id)
        model.finishGrading()
        XCTAssertEqual(model.screen, .end)
    }

    func testCorrections() {
        let model = makeModel()
        withTeams(model)
        model.startGame(); model.startMatch()
        let quiz = model.teams[1].id
        model.adjust(quiz, by: 3)
        model.adjust(quiz, by: -1)
        XCTAssertEqual(model.score(for: quiz), 2, "manual corrections")
    }

    func testPointsVaryAroundTheChosenDifficulty() {
        var s = GameSettings()
        s.selected = Set(bank.categories.map(\.name))
        s.questionCount = 150
        s.difficulty = 5
        var game: [Question] = []
        for seed in 1...8 {
            var rng = SeededRNG(seed: UInt64(seed))
            game += GameBuilder.build(bank: bank, settings: s, rng: &rng)
        }
        let counts = Dictionary(grouping: game, by: \.difficulty).mapValues(\.count)
        XCTAssertTrue(game.allSatisfy { (3...7).contains($0.difficulty) }, "within two of the target")
        XCTAssertGreaterThan(counts[5] ?? 0, counts[4] ?? 0)
        XCTAssertGreaterThan(counts[4] ?? 0, counts[3] ?? 0)
        XCTAssertGreaterThan(counts[6] ?? 0, counts[7] ?? 0)
        XCTAssertGreaterThan(counts[3] ?? 0, 0)
        XCTAssertGreaterThan(counts[7] ?? 0, 0)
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
        model.addTeamToGame("latecomers ")
        XCTAssertEqual(model.teams.map(\.name), ["A", "Latecomers"], "no duplicate")
        XCTAssertEqual(model.roster.map(\.name), ["A"], "the saved roster isn't changed by a mid-game add")
        XCTAssertEqual(model.teamSuggestions(for: "late").map(\.team.name), ["Latecomers"], "but it's remembered")
    }

    // MARK: Venues

    func testVenuesKeepTheirOwnTeamLists() {
        let model = makeModel()
        model.addVenue("Brew Pub")
        withTeams(model, ["Harlem Globetrotters", "Quizzly Bears"])
        model.addVenue("Elks Lodge")
        XCTAssertTrue(model.roster.isEmpty, "new venue, empty list")
        withTeams(model, ["Lodge Legends"])
        model.selectVenue(model.venues.first { $0.name == "Brew Pub" }!.id)
        XCTAssertEqual(model.roster.map(\.name), ["Harlem Globetrotters", "Quizzly Bears"])
        model.addVenue("brew pub")
        XCTAssertEqual(model.venues.count, 2, "same name picks the existing venue")
    }

    func testTeamsAreSuggestedAcrossVenuesWithWhereTheyLastPlayed() {
        let clock = TestClock()
        let model = makeModel(clock: clock)
        model.addVenue("Brew Pub")
        withTeams(model, ["Harlem Globetrotters", "Quizzly Bears"])
        model.settings.questionCount = 1
        model.startGame(); model.startMatch()
        let globetrotters = model.teams[0].id
        model.next()
        if model.screen == .scorecard { model.finishGrading() }
        model.newGameSetup()

        clock.advance(7 * 86_400)
        model.addVenue("Elks Lodge")
        let s = model.teamSuggestions(for: "harlem")
        XCTAssertEqual(s.map(\.team.name), ["Harlem Globetrotters"])
        XCTAssertTrue(s[0].detail.contains("Brew Pub"), s[0].detail)
        XCTAssertTrue(model.teamSuggestions(for: "glob").isEmpty == false, "matches the second word too")
        model.addKnownTeamToRoster(s[0].team.id)
        XCTAssertEqual(model.roster.first?.id, globetrotters, "same team, history follows it")
        XCTAssertTrue(model.teamSuggestions(for: "harlem").isEmpty, "already on tonight's list")

        model.addRosterTeam("QUIZZLY  bears")
        XCTAssertEqual(model.roster.count, 2)
        XCTAssertEqual(model.roster[1].name, "Quizzly Bears", "typing a known name reuses that team")
    }

    func testGamesRecordTheirVenue() {
        let model = makeModel()
        model.addVenue("Brew Pub")
        model.startGame()
        XCTAssertEqual(model.session?.venueName, "Brew Pub")
    }

    func testTwoPointOhRosterMigrates() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"{"sessions":[],"roster":["Big Nuts","Couch Pull Out"]}"#.utf8).write(to: url)
        let model = makeModel(store: SavedGamesStore(url: url))
        XCTAssertEqual(model.roster.map(\.name), ["Big Nuts", "Couch Pull Out"])
        XCTAssertNil(model.currentVenue)
    }

    // MARK: Your questions

    func testImportReadsCSVWithQuotesAndReportsProblems() {
        let model = makeModel()
        let csv = """
        Category,Difficulty,Question,Answer
        Salem History,3,"What river runs along Salem's western edge?",The Willamette River
        Salem History,7,"In ""quotes"", with a comma?",Yes
        ,4,No category given,Fine
        Salem History,,Missing difficulty,Answer
        Salem History,12,Too hard,Answer
        Science,2,What gas do plants take in?,Carbon dioxide
        Salem History,3,"What river runs along Salem's western edge?",Duplicate
        """
        let p = model.previewImport(csv)
        XCTAssertEqual(p.questions.count, 4)
        XCTAssertEqual(p.questions[1].text, "In \"quotes\", with a comma?")
        XCTAssertEqual(p.questions[2].category, "My Questions")
        XCTAssertEqual(p.skipped.count, 2)
        XCTAssertTrue(p.skipped[0].hasPrefix("Line 5"), p.skipped[0])
        XCTAssertEqual(p.duplicates, 1)
        XCTAssertEqual(p.categories, ["My Questions", "Salem History", "Science"])

        model.clearAll()
        model.commitImport(p)
        XCTAssertEqual(model.bank.category(named: "Salem History")?.questions.count, 2)
        XCTAssertEqual(model.bank.category(named: "Science")?.questions.count, 221, "joins the built-in category")
        XCTAssertTrue(model.settings.selected.contains("Salem History"), "selected for the next game")
        XCTAssertEqual(model.previewImport(csv).questions.count, 0, "importing again finds only duplicates")
    }

    func testImportHandlesTabsHeaderlessAndThreeColumns() {
        let model = makeModel()
        XCTAssertEqual(model.previewImport("Salem History\t4\tWhat street runs past the Oregon State Capitol on its north side?\tCourt Street").questions.first?.category, "Salem History")
        let three = model.previewImport("5,What is the capital of Oregon?,Salem")
        XCTAssertEqual(three.questions.first?.category, "My Questions")
        XCTAssertEqual(three.questions.first?.difficulty, 5)
        XCTAssertEqual(model.previewImport("question,answer,difficulty\nWhat is 2+2?,4,1").questions.first?.answer, "4", "header columns in any order")
    }

    func testCustomQuestionsPlayLikeBuiltInOnes() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let model = makeModel(custom: CustomQuestionStore(url: url))
        for i in 1...6 {
            model.saveCustomQuestion(CustomQuestion(category: "Brew Pub Specials", difficulty: i, text: "House question number \(i)?", answer: "Answer \(i)"))
        }
        model.settings.selected = ["Brew Pub Specials"]
        model.setQuestionCount(10)
        XCTAssertEqual(model.settings.questionCount, 6)
        model.startGame(); model.startMatch()
        XCTAssertEqual(Set(model.game.map(\.category)), ["Brew Pub Specials"])
        XCTAssertTrue(model.game.allSatisfy { $0.id.hasPrefix("c") })

        let first = model.game[0]
        let reopened = makeModel(custom: CustomQuestionStore(url: url))
        XCTAssertEqual(reopened.customQuestions.count, 6, "kept on the device")
        XCTAssertNotNil(reopened.bank.question(id: first.id), "same ID next time")

        var edited = reopened.customQuestions[0]
        edited = CustomQuestion(category: edited.category, difficulty: 9, text: edited.text, answer: "Changed")
        reopened.saveCustomQuestion(edited, replacing: reopened.customQuestions[0].id)
        XCTAssertEqual(reopened.customQuestions.count, 6)
        XCTAssertEqual(reopened.customQuestions.first { $0.answer == "Changed" }?.difficulty, 9)
        reopened.deleteCustomQuestions(Set(reopened.customQuestions.map(\.id)))
        XCTAssertNil(reopened.bank.category(named: "Brew Pub Specials"))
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
        playRound(model) { i, j in i == 0 && j < 2 }
        model.finishGrading()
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
        model.next(); model.finishGrading()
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
        playRound(model) { _, j in j == 0 }
        model.finishGrading()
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
        model.settings.roundLength = 3
        model.startGame(); model.startMatch()
        playRound(model) { _, j in j == 0 }
        model.finishGrading()
        model.next()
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
            if model.screen == .scorecard { model.finishGrading() }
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
        playRound(model) { _, j in j == 0 }
        model.finishGrading()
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
        XCTAssertEqual(s.roundLength, 0, "2.0 games were one long round")
        XCTAssertTrue(s.showAnswers)
    }

    func testEveryScreenshotDemoBuilds() {
        let expected: [String: Screen] = ["setup": .setup, "teams": .setup, "saved": .setup, "questions": .setup, "splash": .splash,
                                          "game": .game, "timeup": .game, "answer": .game, "host": .game, "room": .game,
                                          "scorecard": .scorecard, "dashboard": .game, "tiebreaker": .tiebreaker, "end": .end]
        for (name, screen) in expected {
            let model = makeModel()
            model.applyDemo(name)
            XCTAssertEqual(model.screen, screen, name)
        }
        let saved = makeModel(); saved.applyDemo("saved")
        XCTAssertEqual(saved.unfinishedGames.first?.index, 10)
        let q = makeModel(); q.applyDemo("questions")
        XCTAssertEqual(q.customQuestions.count, 4)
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
