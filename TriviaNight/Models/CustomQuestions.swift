import Foundation

/// A question the host added, by import or by hand.
struct CustomQuestion: Codable, Hashable, Identifiable {
    var id: String
    var category: String
    var difficulty: Int
    var text: String
    var answer: String
    var addedAt: Date

    init(category: String, difficulty: Int, text: String, answer: String, addedAt: Date = Date()) {
        let cat = category.trimmingCharacters(in: .whitespacesAndNewlines)
        self.category = cat.isEmpty ? CustomQuestion.defaultCategory : cat
        self.difficulty = min(10, max(1, difficulty))
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.answer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        self.addedAt = addedAt
        id = CustomQuestion.makeID(self.text)
    }

    static let defaultCategory = "My Questions"

    /// "c" plus 12 hex characters from a hash of the normalized question text, so the same
    /// question always gets the same ID and the no-repeat history keeps working.
    static func makeID(_ text: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325        // FNV-1a, 64-bit
        for b in Clash.normalize(text).utf8 {
            h ^= UInt64(b)
            h = h &* 0x0000_0100_0000_01b3
        }
        let hex = String(h & 0xffff_ffff_ffff, radix: 16)
        return "c" + String(repeating: "0", count: max(0, 12 - hex.count)) + hex
    }

    var asQuestion: Question {
        Question(id: id, category: category, difficulty: difficulty, text: text, answer: answer)
    }
}

/// What an import would do, shown to the host before anything is saved.
struct ImportPreview: Equatable {
    var questions: [CustomQuestion] = []
    var skipped: [String] = []        // "Line 7: no difficulty"
    var duplicates = 0                // already in the app

    var categories: [String] { Array(Set(questions.map(\.category))).sorted() }
}

enum QuestionImporter {
    static let template = """
    category,difficulty,question,answer
    Salem History,3,"What river runs along Salem's western edge?",The Willamette River
    Salem History,6,"In what year did Salem become Oregon's capital?",1855
    Brew Pub Specials,2,"What hop-forward style does IPA stand for?",India Pale Ale
    My Questions,5,"Write your question here, with commas inside quotes",Your answer
    """

    /// `existingTexts` holds the normalized wording of every question already in the app, so
    /// re-importing the same file or a built-in question counts as a duplicate.
    /// Reads CSV or tab-separated text with columns category, difficulty, question, answer.
    /// A header row is optional; with one, columns can come in any order. Without one, four
    /// columns mean category/difficulty/question/answer and three mean difficulty/question/answer.
    static func preview(_ text: String, existingTexts: Set<String>, now: Date = Date()) -> ImportPreview {
        var out = ImportPreview()
        let rows = parse(text)
        guard !rows.isEmpty else {
            out.skipped.append("The file is empty.")
            return out
        }
        var cols: (cat: Int?, diff: Int, q: Int, a: Int)
        var first = 0
        let header = rows[0].map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        if header.contains(where: { $0.contains("question") }) {
            func find(_ names: [String]) -> Int? { header.firstIndex { h in names.contains { h.contains($0) } } }
            guard let q = find(["question"]), let a = find(["answer"]), let d = find(["difficulty", "level", "points"]) else {
                out.skipped.append("Line 1: the header needs question, answer and difficulty columns.")
                return out
            }
            cols = (find(["category", "round", "topic"]), d, q, a)
            first = 1
        } else if rows[0].count >= 4 {
            cols = (0, 1, 2, 3)
        } else {
            cols = (nil, 0, 1, 2)
        }

        var seen = existingTexts
        for (i, row) in rows.enumerated() where i >= first {
            let line = i + 1
            if row.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { continue }
            func cell(_ c: Int?) -> String { c.flatMap { row.indices.contains($0) ? row[$0] : nil }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            let q = cell(cols.q), a = cell(cols.a), d = cell(cols.diff)
            if q.isEmpty { out.skipped.append("Line \(line): no question"); continue }
            if a.isEmpty { out.skipped.append("Line \(line): no answer"); continue }
            guard let level = Int(d), (1...10).contains(level) else {
                out.skipped.append("Line \(line): difficulty must be a number from 1 to 10" + (d.isEmpty ? "" : " (found “\(d)”)"))
                continue
            }
            let item = CustomQuestion(category: cell(cols.cat), difficulty: level, text: q, answer: a, addedAt: now)
            let key = Clash.normalize(item.text)
            if seen.contains(key) { out.duplicates += 1; continue }
            seen.insert(key)
            out.questions.append(item)
        }
        return out
    }

    /// Splits CSV (or tab-separated) text into rows of cells, honoring quoted cells with
    /// commas, doubled quotes and line breaks inside them.
    static func parse(_ text: String) -> [[String]] {
        let firstLine = text.prefix { $0 != "\n" && $0 != "\r" }
        let sep: Character = firstLine.contains("\t") && !firstLine.contains(",") ? "\t" : ","
        var rows: [[String]] = []
        var row: [String] = []
        var cell = ""
        var quoted = false
        var chars = Array(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        if chars.first == "\u{FEFF}" { chars.removeFirst() }
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" { cell.append("\""); i += 1 } else { quoted = false }
                } else {
                    cell.append(c)
                }
            } else if c == "\"" && cell.trimmingCharacters(in: .whitespaces).isEmpty {
                cell = ""
                quoted = true
            } else if c == sep {
                row.append(cell); cell = ""
            } else if c == "\n" {
                row.append(cell); cell = ""
                rows.append(row); row = []
            } else {
                cell.append(c)
            }
            i += 1
        }
        if !cell.isEmpty || !row.isEmpty { row.append(cell); rows.append(row) }
        return rows
    }
}

/// The host's own questions, kept on the device.
final class CustomQuestionStore {
    private let url: URL?
    private(set) var questions: [CustomQuestion] = []

    init(url: URL? = CustomQuestionStore.defaultURL) {
        self.url = url
        if let url, let data = try? Data(contentsOf: url) {
            let d = JSONDecoder()
            d.dateDecodingStrategy = .iso8601
            questions = (try? d.decode([CustomQuestion].self, from: data)) ?? []
        }
    }

    static var defaultURL: URL? {
        let fm = FileManager.default
        guard let dir = try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return nil }
        return dir.appendingPathComponent("custom-questions.json")
    }

    func add(_ items: [CustomQuestion]) {
        let existing = Set(questions.map(\.id))
        questions += items.filter { !existing.contains($0.id) }
        save()
    }

    /// Replaces a question (its ID changes if the wording changes).
    func replace(_ oldID: String, with item: CustomQuestion) {
        if let i = questions.firstIndex(where: { $0.id == oldID }) {
            questions[i] = item
        } else {
            questions.append(item)
        }
        var seen = Set<String>()
        questions = questions.filter { seen.insert($0.id).inserted }
        save()
    }

    func delete(_ ids: Set<String>) {
        questions.removeAll { ids.contains($0.id) }
        save()
    }

    private func save() {
        guard let url else { return }
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        if let data = try? e.encode(questions) { try? data.write(to: url, options: .atomic) }
    }
}

extension QuestionBank {
    /// The built-in bank plus the host's questions. A custom category with a built-in name
    /// joins that category; any other name becomes a new category after the built-in ones.
    func merging(_ custom: [CustomQuestion]) -> QuestionBank {
        guard !custom.isEmpty else { return self }
        let grouped = Dictionary(grouping: custom, by: \.category)
        var cats = categories.map { cat -> Category in
            guard let extra = grouped[cat.name] else { return cat }
            return Category(name: cat.name, icon: cat.icon, questions: cat.questions + extra.map(\.asQuestion))
        }
        let builtInNames = Set(categories.map(\.name))
        for name in grouped.keys.sorted() where !builtInNames.contains(name) {
            cats.append(Category(name: name, icon: "custom", questions: grouped[name]!.map(\.asQuestion)))
        }
        return QuestionBank(categories: cats, tiebreakers: tiebreakers)
    }
}
