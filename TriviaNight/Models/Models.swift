import Foundation

struct Question: Identifiable, Hashable {
    let id: String          // permanent ID from questions.json, e.g. "q1a2b3c4d5e6f"
    let category: String
    let difficulty: Int     // 1...10
    let text: String
    let answer: String
    /// Normalized forms used to keep clashing questions out of the same game.
    let answerKey: String
    let answerCore: String
    let textKey: String

    init(id: String, category: String, difficulty: Int, text: String, answer: String) {
        self.id = id
        self.category = category
        self.difficulty = difficulty
        self.text = text
        self.answer = answer
        answerKey = Clash.normalize(answer)
        answerCore = Clash.core(answerKey)
        textKey = " " + Clash.normalize(text) + " "
    }

    /// Points a team earns for getting it right: the question's difficulty.
    var points: Int { difficulty }
}

/// Two questions clash when they share an answer ("Who wrote Hamlet?" and "Who wrote Romeo and
/// Juliet?") or when one question's text gives away the other's answer. The picker keeps
/// clashing questions out of the same game when the bank has alternatives.
enum Clash {
    /// Same rules as scripts/import_questions.py: fold accents and case, drop . ' ` and ’,
    /// turn anything else that isn't a letter or digit into a space, collapse spaces.
    static func normalize(_ s: String) -> String {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).lowercased()
        var out = ""
        out.reserveCapacity(folded.count)
        var lastSpace = true
        for ch in folded {
            if ch == "." || ch == "'" || ch == "’" || ch == "`" { continue }
            if (ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9") {
                out.append(ch)
                lastSpace = false
            } else if !lastSpace {
                out.append(" ")
                lastSpace = true
            }
        }
        if out.hasSuffix(" ") { out.removeLast() }
        return out
    }

    static func core(_ key: String) -> String {
        for article in ["the ", "a ", "an "] where key.hasPrefix(article) {
            return String(key.dropFirst(article.count))
        }
        return key
    }

    static func between(_ a: Question, _ b: Question) -> Bool {
        if a.id == b.id { return false }
        if a.answerKey.count > 2 && a.answerKey == b.answerKey { return true }
        return givesAway(a, b) || givesAway(b, a)
    }

    /// True when `other`'s text contains `q`'s answer as whole words.
    static func givesAway(_ q: Question, _ other: Question) -> Bool {
        guard q.answerCore.count >= 5 else { return false }
        return other.textKey.contains(" " + q.answerCore + " ")
    }

    static func any(_ q: Question, in others: [Question]) -> Bool {
        others.contains { between(q, $0) }
    }
}

/// Fast clash checks while building a game: set lookups instead of comparing every pair,
/// so even a game using the whole bank builds quickly.
struct ClashTracker {
    private var answers = Set<String>()
    private var cores = Set<String>()
    private var grams = Set<String>()
    private var gramCache: [String: Set<String>] = [:]

    init(_ questions: [Question] = []) {
        for q in questions { add(q) }
    }

    /// Every run of 1 to 8 consecutive words in a normalized text.
    static func grams(of textKey: String) -> Set<String> {
        let words = textKey.split(separator: " ")
        var out = Set<String>()
        for i in words.indices {
            var g = ""
            for j in i..<min(i + 8, words.count) {
                if j > i { g += " " }
                g += words[j]
                out.insert(g)
            }
        }
        return out
    }

    private mutating func gramsFor(_ q: Question) -> Set<String> {
        if let g = gramCache[q.id] { return g }
        let g = ClashTracker.grams(of: q.textKey)
        gramCache[q.id] = g
        return g
    }

    mutating func clashes(_ q: Question) -> Bool {
        if q.answerKey.count > 2 && answers.contains(q.answerKey) { return true }
        if q.answerCore.count >= 5 && grams.contains(q.answerCore) { return true }
        if !cores.isEmpty && !cores.isDisjoint(with: gramsFor(q)) { return true }
        return false
    }

    mutating func add(_ q: Question) {
        if q.answerKey.count > 2 { answers.insert(q.answerKey) }
        if q.answerCore.count >= 5 { cores.insert(q.answerCore) }
        grams.formUnion(gramsFor(q))
    }
}

/// A "closest number wins" question, used only to break a tie for first place.
struct Tiebreaker: Identifiable, Hashable {
    let id: String
    let text: String
    let answer: Double
    let display: String     // how the answer reads on screen, e.g. "88 keys"
}

struct Category: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let icon: String
    let questions: [Question]
}

struct QuestionBank {
    let categories: [Category]
    let tiebreakers: [Tiebreaker]
    private let byID: [String: Question]
    private let tiebreakerByID: [String: Tiebreaker]

    init(categories: [Category], tiebreakers: [Tiebreaker] = []) {
        self.categories = categories
        self.tiebreakers = tiebreakers
        var map: [String: Question] = [:]
        for cat in categories { for q in cat.questions { map[q.id] = q } }
        byID = map
        tiebreakerByID = Dictionary(tiebreakers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private struct File: Decodable {
        struct Cat: Decodable { let name: String; let icon: String; let questions: [Q] }
        struct Q: Decodable { let id: String?; let d: Int; let q: String; let a: String }
        let categories: [Cat]
    }

    private struct TiebreakerFile: Decodable {
        struct T: Decodable { let id: String; let q: String; let a: Double; let display: String }
        let questions: [T]
    }

    init(data: Data, tiebreakerData: Data? = nil) throws {
        let file = try JSONDecoder().decode(File.self, from: data)
        let cats = file.categories.map { cat in
            Category(
                name: cat.name,
                icon: cat.icon,
                questions: cat.questions.enumerated().map { i, q in
                    Question(id: q.id ?? "\(cat.name)|\(i)", category: cat.name, difficulty: q.d, text: q.q, answer: q.a)
                }
            )
        }
        var ties: [Tiebreaker] = []
        if let tiebreakerData, let tf = try? JSONDecoder().decode(TiebreakerFile.self, from: tiebreakerData) {
            ties = tf.questions.map { Tiebreaker(id: $0.id, text: $0.q, answer: $0.a, display: $0.display) }
        }
        self.init(categories: cats, tiebreakers: ties)
    }

    static func loadBundled(_ bundle: Bundle = .main) -> QuestionBank {
        guard let url = bundle.url(forResource: "questions", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            return QuestionBank(categories: [])
        }
        let ties = bundle.url(forResource: "tiebreakers", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
        return (try? QuestionBank(data: data, tiebreakerData: ties)) ?? QuestionBank(categories: [])
    }

    func category(named name: String) -> Category? {
        categories.first { $0.name == name }
    }

    func question(id: String) -> Question? { byID[id] }
    func tiebreaker(id: String) -> Tiebreaker? { tiebreakerByID[id] }

    var totalQuestions: Int { byID.count }
}

struct GameSettings: Equatable, Codable {
    var selected: Set<String> = []
    var questionCount: Int = 20
    var difficulty: Int = 5
    var advanced: Bool = false
    var categoryDifficulty: [String: Int] = [:]
    var timerSeconds: Int = 30
    /// Random mix: ignores categories and difficulty, keeps count and timer.
    var random: Bool = false
    /// Questions per round. The scorecard comes up at the end of each round. 0 = the whole game is one round.
    var roundLength: Int = 10
    /// Whether the slides have a Show Answer button. Off: answers come out on the scorecard at the end of the round.
    var showAnswers: Bool = true

    static let roundChoices = [0, 5, 10, 15, 20]

    static let timerRange = 10...120
    static let difficultyRange = 1...10

    init() {}

    // Decoded by hand so games saved by an older build still load when fields are added.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        selected = try c.decodeIfPresent(Set<String>.self, forKey: .selected) ?? []
        questionCount = try c.decodeIfPresent(Int.self, forKey: .questionCount) ?? 20
        difficulty = try c.decodeIfPresent(Int.self, forKey: .difficulty) ?? 5
        advanced = try c.decodeIfPresent(Bool.self, forKey: .advanced) ?? false
        categoryDifficulty = try c.decodeIfPresent([String: Int].self, forKey: .categoryDifficulty) ?? [:]
        timerSeconds = try c.decodeIfPresent(Int.self, forKey: .timerSeconds) ?? 30
        random = try c.decodeIfPresent(Bool.self, forKey: .random) ?? false
        // Games saved by 2.0 had no rounds: treat the whole game as one round.
        roundLength = try c.decodeIfPresent(Int.self, forKey: .roundLength) ?? 0
        showAnswers = try c.decodeIfPresent(Bool.self, forKey: .showAnswers) ?? true
    }

    func difficulty(for category: String) -> Int {
        advanced ? (categoryDifficulty[category] ?? difficulty) : difficulty
    }

    /// True when two settings would pick different questions (timer changes don't count).
    func picksDifferently(from other: GameSettings) -> Bool {
        if random != other.random { return true }
        if random { return false }
        if selected != other.selected || advanced != other.advanced { return true }
        if advanced {
            return selected.contains { difficulty(for: $0) != other.difficulty(for: $0) }
        }
        return difficulty != other.difficulty
    }

    static func describe(_ d: Int) -> String {
        switch d {
        case ...2: return "Easy: most people will know it"
        case 3...4: return "Casual: a little thinking required"
        case 5...6: return "Medium: a good mix for a typical crowd"
        case 7...8: return "Hard: rewards people who read and remember"
        default: return "Expert: for serious trivia buffs"
        }
    }
}

enum GameBuilder {
    /// Picks questions for a game.
    /// - Spreads the count evenly across the selected categories.
    /// - Within a category, prefers questions not in `avoiding`, then the closest difficulty.
    /// - Never picks anything in `excluding` (questions already in this game).
    /// - Interleaves categories so the same one rarely appears twice in a row.
    /// - With `settings.random`, hands off to `buildRandom`.
    static func build<R: RandomNumberGenerator>(
        bank: QuestionBank,
        settings: GameSettings,
        avoiding used: Set<String> = [],
        excluding: Set<String> = [],
        alongside: [Question] = [],
        rng: inout R
    ) -> [Question] {
        if settings.random {
            return buildRandom(bank: bank, count: settings.questionCount, avoiding: used, excluding: excluding, alongside: alongside, rng: &rng)
        }
        let cats = bank.categories
            .filter { settings.selected.contains($0.name) }
            .map { Category(name: $0.name, icon: $0.icon, questions: $0.questions.filter { !excluding.contains($0.id) }) }
            .shuffled(using: &rng)
        guard !cats.isEmpty else { return [] }

        let available = cats.reduce(0) { $0 + $1.questions.count }
        var remaining = max(0, min(settings.questionCount, available))
        var perCategory: [String: Int] = Dictionary(uniqueKeysWithValues: cats.map { ($0.name, 0) })
        var i = 0
        while remaining > 0 {
            let cat = cats[i % cats.count]
            if perCategory[cat.name, default: 0] < cat.questions.count {
                perCategory[cat.name, default: 0] += 1
                remaining -= 1
            }
            i += 1
        }

        var picks: [String: [Question]] = [:]
        var tracker = ClashTracker(alongside)
        for cat in cats {
            let target = settings.difficulty(for: cat.name)
            let ranked = cat.questions.shuffled(using: &rng).enumerated().sorted { a, b in
                let ua = used.contains(a.element.id), ub = used.contains(b.element.id)
                if ua != ub { return !ua }
                let da = abs(a.element.difficulty - target), db = abs(b.element.difficulty - target)
                if da != db { return da < db }
                return a.offset < b.offset
            }.map(\.element)
            // Each slot gets its own target near the chosen level (see spreadTarget), so point values
            // vary. For each slot: unplayed before played (a repeat is worse than anything else),
            // then no clash before clash, then the closest difficulty.
            let want = perCategory[cat.name, default: 0]
            var buckets: [[[Question]]] = Array(repeating: Array(repeating: [], count: 11), count: 2)
            for q in ranked where (1...10).contains(q.difficulty) {
                buckets[used.contains(q.id) ? 1 : 0][q.difficulty].append(q)
            }
            func take(near t: Int) -> Question? {
                for tier in 0..<2 {
                    for allowClash in [false, true] {
                        for dist in 0...9 {
                            for d in Set([t - dist, t + dist]).sorted() where (1...10).contains(d) {
                                if let i = buckets[tier][d].firstIndex(where: { allowClash || !tracker.clashes($0) }) {
                                    return buckets[tier][d].remove(at: i)
                                }
                            }
                        }
                    }
                }
                return nil
            }
            var chosen: [Question] = []
            for _ in 0..<want {
                guard let q = take(near: spreadTarget(target, using: &rng)) else { break }
                chosen.append(q)
                tracker.add(q)
            }
            picks[cat.name] = chosen.shuffled(using: &rng)
        }

        var out: [Question] = []
        var added = true
        while added {
            added = false
            for cat in cats {
                if var list = picks[cat.name], !list.isEmpty {
                    out.append(list.removeFirst())
                    picks[cat.name] = list
                    added = true
                }
            }
        }
        return out
    }

    /// A target difficulty near the host's choice: about 40% right on it, 20% one step to either
    /// side, 10% two steps to either side (kept within 1-10). Points equal difficulty, so a game set
    /// to 5 has mostly 4-, 5- and 6-point questions with a few 3s and 7s.
    static func spreadTarget<R: RandomNumberGenerator>(_ level: Int, using rng: inout R) -> Int {
        let roll = Double.random(in: 0..<1, using: &rng)
        let offset: Int
        switch roll {
        case ..<0.4: offset = 0
        case ..<0.6: offset = -1
        case ..<0.8: offset = 1
        case ..<0.9: offset = -2
        default: offset = 2
        }
        return min(10, max(1, level + offset))
    }

    /// Random mix.
    /// 1. Each slot's category is random, but never the previous one, and no category
    ///    comes back until at least five others have (fewer if the bank is smaller).
    /// 2. Each slot's difficulty comes from a bell-shaped spread around 5:
    ///    about 15% at 1-3, 60% at 4-7, 25% at 8-10.
    /// 3. The slot takes an unplayed question from that category closest to that difficulty,
    ///    falling back to played questions only when a category has no unplayed ones left.
    static func buildRandom<R: RandomNumberGenerator>(
        bank: QuestionBank,
        count: Int,
        avoiding used: Set<String> = [],
        excluding: Set<String> = [],
        alongside: [Question] = [],
        rng: inout R
    ) -> [Question] {
        var pools: [String: [Question]] = [:]
        for cat in bank.categories {
            pools[cat.name] = cat.questions.filter { !excluding.contains($0.id) }.shuffled(using: &rng)
        }
        let available = pools.values.reduce(0) { $0 + $1.count }
        let total = max(0, min(count, available))
        let gap = min(5, max(0, bank.categories.count - 1))
        var recent: [String] = []
        var out: [Question] = []
        var tracker = ClashTracker(alongside)

        while out.count < total {
            let nonEmpty = bank.categories.map(\.name).filter { !(pools[$0]?.isEmpty ?? true) }
            guard !nonEmpty.isEmpty else { break }
            var choices = nonEmpty.filter { !recent.suffix(gap).contains($0) }
            if choices.isEmpty { choices = nonEmpty.filter { $0 != recent.last } }
            if choices.isEmpty { choices = nonEmpty }
            // Prefer categories that still have unplayed questions.
            let fresh = choices.filter { pools[$0]!.contains { !used.contains($0.id) } }
            if !fresh.isEmpty { choices = fresh }
            let cat = choices.randomElement(using: &rng)!
            let target = randomDifficulty(using: &rng)
            var pool = pools[cat]!
            // Rank: unplayed first, then no clash, then closest to the slot's difficulty.
            var best = pool.startIndex
            var bestKey = (2, 2, Int.max)
            for i in pool.indices {
                let u = used.contains(pool[i].id) ? 1 : 0
                if u > bestKey.0 { continue }
                let c = tracker.clashes(pool[i]) ? 1 : 0
                let key = (u, c, abs(pool[i].difficulty - target))
                if key < bestKey { bestKey = key; best = i }
                if key == (0, 0, 0) { break }
            }
            let picked = pool.remove(at: best)
            tracker.add(picked)
            out.append(picked)
            pools[cat] = pool
            recent.append(cat)
        }
        return out
    }

    static func randomDifficulty<R: RandomNumberGenerator>(using rng: inout R) -> Int {
        let roll = Double.random(in: 0..<1, using: &rng)
        if roll < 0.15 { return Int.random(in: 1...3, using: &rng) }
        if roll < 0.75 { return Int.random(in: 4...7, using: &rng) }
        return Int.random(in: 8...10, using: &rng)
    }

    /// Next tiebreaker: unplayed first, then any not yet used in this tiebreak, then anything.
    static func pickTiebreaker<R: RandomNumberGenerator>(
        bank: QuestionBank,
        avoiding used: Set<String>,
        excluding: Set<String>,
        rng: inout R
    ) -> Tiebreaker? {
        let pool = bank.tiebreakers.filter { !excluding.contains($0.id) }
        let fresh = pool.filter { !used.contains($0.id) }
        return (fresh.isEmpty ? pool : fresh).randomElement(using: &rng) ?? bank.tiebreakers.randomElement(using: &rng)
    }
}

/// Remembers every question that has been shown on screen, across games and app launches,
/// so the app doesn't repeat a question until it has used up the unplayed ones.
final class PlayHistory {
    private let url: URL?
    private(set) var played: Set<String>

    init(url: URL? = PlayHistory.defaultURL) {
        self.url = url
        if let url, let data = try? Data(contentsOf: url),
           let ids = try? JSONDecoder().decode([String].self, from: data) {
            played = Set(ids)
        } else {
            played = []
        }
    }

    static var defaultURL: URL? {
        let fm = FileManager.default
        guard let dir = try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return nil }
        return dir.appendingPathComponent("played-questions.json")
    }

    func contains(_ id: String) -> Bool { played.contains(id) }

    func markPlayed(_ id: String) {
        guard played.insert(id).inserted else { return }
        save()
    }

    func reset() {
        played = []
        save()
    }

    private func save() {
        guard let url, let data = try? JSONEncoder().encode(played.sorted()) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

/// Deterministic random numbers, for confetti layouts and tests.
struct SeededRNG: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
