import SwiftUI

// MARK: - Host controls (device, while the TV shows the room view)

struct HostGameView: View {
    let model: AppModel
    @State private var sheet: GameSheet?

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > 760
            VStack(spacing: 0) {
                header
                    .padding(.bottom, 12)
                ProgressBar(value: Double(model.index + 1) / Double(max(model.game.count, 1)))
                ScrollView {
                    if wide {
                        HStack(alignment: .top, spacing: 18) {
                            VStack(spacing: 14) { questionCard; nextUp }
                            VStack(spacing: 14) { timerCard; scoringCard }
                                .frame(width: min(420, geo.size.width * 0.4))
                        }
                        .padding(.vertical, 16)
                    } else {
                        VStack(spacing: 14) { questionCard; timerCard; scoringCard; nextUp }
                            .padding(.vertical, 16)
                    }
                }
                .scrollIndicators(.hidden)
                GameNavBar(model: model, s: 0.75, compact: geo.size.width < 500)
                    .padding(.top, 10)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .overlay(TimeUpBorder(model: model, lineWidth: 8))
        .gameSheets(model: model, sheet: $sheet)
        .background { GameKeyboardShortcuts(model: model, sheet: $sheet) }
    }

    private var header: some View {
        HStack(spacing: 12) {
            (Text("Question \(model.index + 1) ").foregroundStyle(Theme.text)
             + Text("of \(model.game.count)").foregroundStyle(Theme.muted))
                .font(Theme.display(22, .bold))
                .fixedSize()
            ViewThatFits(in: .horizontal) {
                HStack { TVBadge(); Spacer(minLength: 8) }
                HStack { TVBadge(compact: true); Spacer(minLength: 8) }
            }
            GameMenu(model: model, sheet: $sheet, size: 14)
        }
    }

    private var questionCard: some View {
        HostCard {
            VStack(alignment: .leading, spacing: 12) {
                if let q = model.current {
                    QuestionChips(question: q, scored: !model.teams.isEmpty, s: 0.7)
                    Text(q.text)
                        .font(Theme.display(26, .bold))
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("ANSWER").font(Theme.body(12, .bold)).tracking(2).foregroundStyle(Theme.teal.opacity(0.8))
                        Text(q.answer).font(Theme.body(19, .semibold)).foregroundStyle(Theme.teal)
                    }
                    Label(!model.showAnswers ? "Answers stay off the TV until the scorecard"
                          : (model.revealed ? "Answer is showing on the TV" : "Answer is hidden on the TV"),
                          systemImage: model.showAnswers && model.revealed ? "eye" : "eye.slash")
                        .font(Theme.body(13, .medium))
                        .foregroundStyle(model.showAnswers && model.revealed ? Theme.teal : Theme.dim)
                }
            }
        }
    }

    private var timerCard: some View {
        HostCard {
            HStack(spacing: 16) {
                TimerRing(model: model).frame(width: 74, height: 74)
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.timerStartedAt == nil ? "Read the question, then start the clock." : "Clock is running on the TV.")
                        .font(Theme.body(14))
                        .foregroundStyle(Theme.muted)
                    StartTimerButton(model: model, size: 16, compact: false)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var scoringCard: some View {
        HostCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(model.rounds.count > 1 ? "Round \(model.currentRound + 1) of \(model.rounds.count)" : "Scoring")
                        .font(Theme.display(18, .bold)).foregroundStyle(Theme.text)
                    Spacer()
                    Button("Scores") { sheet = .scores }
                        .font(Theme.body(14, .semibold))
                        .foregroundStyle(Theme.amber)
                        .buttonStyle(.borderless)
                }
                let left = model.currentRoundRange.upperBound - model.index - 1
                Text(left == 0
                     ? (model.scorecardAtRoundEnd ? "Last question of the round. Next brings up the scorecard." : "Last question.")
                     : "\(left) more \(left == 1 ? "question" : "questions") before the scorecard.")
                    .font(Theme.body(14)).foregroundStyle(Theme.muted)
                if !model.teams.isEmpty {
                    Button("Grade this round so far") { model.openScorecard() }
                        .font(Theme.body(14, .semibold))
                        .foregroundStyle(Theme.teal)
                        .buttonStyle(.borderless)
                    if let top = model.standings.first {
                        Text("Leading: \(top.team.name), \(top.score)")
                            .font(Theme.body(13, .medium))
                            .foregroundStyle(Theme.dim)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var nextUp: some View {
        if let n = model.nextQuestion {
            HostCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("NEXT UP · \(n.category.uppercased()) · \(n.points) PTS")
                        .font(Theme.body(12, .bold)).tracking(1.5).foregroundStyle(Theme.dim)
                    Text(n.text).font(Theme.body(15)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

struct HostCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.bg2))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line))
    }
}

/// Shows the host the TV is connected and getting its own picture.
struct TVBadge: View {
    var compact = false
    var body: some View {
        Label("TV connected", systemImage: "tv")
            .labelStyle(TVBadgeLabelStyle(compact: compact))
            .lineLimit(1)
            .fixedSize()
            .font(Theme.body(12, .semibold))
            .foregroundStyle(Theme.teal)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Theme.teal.opacity(0.12)))
            .accessibilityLabel("TV connected. The TV shows the room's view.")
    }
}

struct TVBadgeLabelStyle: LabelStyle {
    var compact: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon
            if !compact { configuration.title }
        }
    }
}

// MARK: - Scores

/// Full-screen standings with the host's controls: +/− corrections, add or rename a team,
/// and (with a second screen) put the scores up on the TV.
struct ScoresView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var newTeam = ""
    @State private var renaming: Team?
    @State private var renameText = ""

    var body: some View {
        ZStack {
            BackgroundView()
            GeometryReader { geo in
                let s = scale(geo.size)
                VStack(spacing: 18) {
                    HStack {
                        Text("Scores")
                            .font(Theme.display(max(30, 54 * s), .heavy))
                            .foregroundStyle(Theme.text)
                        Spacer()
                        Button("Done") { dismiss() }
                            .buttonStyle(PrimaryButtonStyle(size: 18))
                            .keyboardShortcut(.escape, modifiers: [])
                    }
                    if model.hostScreenActive {
                        Toggle(isOn: Binding(get: { model.showScoresOnTV }, set: { model.showScoresOnTV = $0 })) {
                            Label("Show the scores on the TV", systemImage: "tv")
                                .font(Theme.body(16, .semibold))
                                .foregroundStyle(Theme.text)
                        }
                        .tint(Theme.teal)
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.bg2))
                    }
                    ScrollView {
                        VStack(spacing: 10) {
                            if model.teams.isEmpty {
                                Text("No teams yet. Add one below and it can be checked off on the next scorecard.")
                                    .font(Theme.body(17))
                                    .foregroundStyle(Theme.muted)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            ForEach(model.standings) { row in
                                scoreRow(row, s: s)
                            }
                            addTeamRow
                                .padding(.top, 8)
                        }
                        .frame(maxWidth: 900)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollIndicators(.hidden)
                }
                .padding(.horizontal, max(18, 40 * s))
                .padding(.vertical, max(16, 32 * s))
            }
        }
        .preferredColorScheme(.dark)
        .alert("Rename team", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Team name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") { if let t = renaming { model.renameGameTeam(t.id, to: renameText) } }
        }
    }

    private func scoreRow(_ row: Standing, s: CGFloat) -> some View {
        let size = max(18, 30 * s)
        return HStack(spacing: 14) {
            Text("\(row.rank)")
                .font(Theme.display(size * 0.8, .heavy))
                .foregroundStyle(row.rank == 1 ? Theme.amberInk : Theme.muted)
                .frame(width: size * 1.5, height: size * 1.5)
                .background(Circle().fill(row.rank == 1 ? Theme.amber : Theme.surface))
            Button {
                renameText = row.team.name
                renaming = row.team
            } label: {
                Text(row.team.name)
                    .font(Theme.display(size, .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 8)
            Button { model.adjust(row.team.id, by: -1) } label: { Image(systemName: "minus") }
                .buttonStyle(SmallRoundButtonStyle())
                .accessibilityLabel("Take a point from \(row.team.name)")
            Text("\(row.score)")
                .font(Theme.display(size * 1.1, .heavy))
                .monospacedDigit()
                .foregroundStyle(Theme.teal)
                .frame(minWidth: size * 2.2)
            Button { model.adjust(row.team.id, by: 1) } label: { Image(systemName: "plus") }
                .buttonStyle(SmallRoundButtonStyle())
                .accessibilityLabel("Give a point to \(row.team.name)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.bg2))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(row.rank == 1 ? Theme.amber.opacity(0.5) : Theme.line))
    }

    private var addTeamRow: some View {
        HStack(spacing: 10) {
            TextField("Add a team", text: $newTeam)
                .textFieldStyle(.plain)
                .font(Theme.body(17))
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.bg2))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
                .submitLabel(.done)
                .onSubmit(add)
            Button("Add", action: add)
                .buttonStyle(GhostButtonStyle(size: 16))
                .disabled(newTeam.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func add() {
        model.addTeamToGame(newTeam)
        newTeam = ""
    }
}

struct SmallRoundButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(Theme.text)
            .frame(width: 36, height: 36)
            .background(Circle().fill(configuration.isPressed ? Theme.line : Theme.surface))
            .overlay(Circle().stroke(Theme.line))
    }
}

/// Standings as rows, used on the wrap-up screen and the TV scoreboard.
struct StandingsList: View {
    let model: AppModel
    let rows: [Standing]
    var size: CGFloat = 24

    var body: some View {
        VStack(spacing: size * 0.35) {
            ForEach(rows) { row in
                HStack(spacing: size * 0.6) {
                    Text("\(row.rank)")
                        .font(Theme.display(size * 0.8, .heavy))
                        .foregroundStyle(row.rank == 1 ? Theme.amberInk : Theme.muted)
                        .frame(width: size * 1.5, height: size * 1.5)
                        .background(Circle().fill(row.rank == 1 ? Theme.amber : Theme.surface))
                    Text(row.team.name)
                        .font(Theme.display(size, .bold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if row.team.id == model.session?.tiebreakWinner {
                        Text("won the tiebreaker")
                            .font(Theme.body(size * 0.5, .semibold))
                            .foregroundStyle(Theme.amber)
                    }
                    Spacer(minLength: 8)
                    Text("\(row.score)")
                        .font(Theme.display(size * 1.1, .heavy))
                        .monospacedDigit()
                        .foregroundStyle(Theme.teal)
                }
                .padding(.horizontal, size * 0.7)
                .padding(.vertical, size * 0.35)
                .background(RoundedRectangle(cornerRadius: size * 0.6, style: .continuous).fill(Theme.surface.opacity(0.7)))
            }
        }
    }
}

/// Standings on the TV when the host puts them up.
struct ScoreboardView: View {
    let model: AppModel

    var body: some View {
        ZStack {
            BackgroundView()
            GeometryReader { geo in
                let s = scale(geo.size)
                VStack(spacing: 24 * s) {
                    Text("STANDINGS")
                        .font(Theme.body(20 * s, .bold))
                        .tracking(6 * s)
                        .foregroundStyle(Theme.amber)
                    Text("After question \(model.index + 1) of \(model.game.count)")
                        .font(Theme.display(40 * s, .bold))
                        .foregroundStyle(Theme.text)
                    StandingsList(model: model, rows: Array(model.standings.prefix(10)), size: 36 * s)
                        .frame(maxWidth: 1100 * s)
                }
                .padding(40 * s)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

// MARK: - Jump

struct JumpView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text("Type a question number from 1 to \(model.game.count). You’re on \(model.index + 1).")
                    .font(Theme.body(16))
                    .foregroundStyle(Theme.muted)
                TextField("Question number", text: $text)
                    .keyboardType(.numberPad)
                    .font(Theme.display(40))
                    .monospacedDigit()
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Theme.bg2))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
                    .focused($focused)
                    .onSubmit(go)
                if let n = number, !(1...max(1, model.game.count)).contains(n) {
                    Text("There are \(model.game.count) questions in this game.")
                        .font(Theme.body(14)).foregroundStyle(Theme.amber)
                }
                Button("Go to question") { go() }
                    .buttonStyle(PrimaryButtonStyle(size: 20))
                    .disabled(!valid)
                Spacer()
            }
            .padding(22)
            .background(Theme.bg)
            .navigationTitle("Jump to a question")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { focused = true }
    }

    private var number: Int? { Int(text.trimmingCharacters(in: .whitespaces)) }
    private var valid: Bool { number.map { (1...max(1, model.game.count)).contains($0) } ?? false }

    private func go() {
        guard valid, let n = number else { return }
        model.jump(to: n)
        dismiss()
    }
}

// MARK: - Edit Game

/// Change difficulty, timer or the question mix mid-game. Questions already played stay played;
/// changes apply from the next question on.
struct EditGameView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft = GameSettings()
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("Changes start with the next question. Questions you’ve already played stay played.")
                        .font(Theme.body(15))
                        .foregroundStyle(Theme.muted)

                    section("Question mix") {
                        RandomToggle(isOn: $draft.random)
                        CategoryGrid(bank: model.bank,
                                     isOn: { draft.selected.contains($0) },
                                     toggle: { name in
                                         if draft.selected.contains(name) { draft.selected.remove(name) } else { draft.selected.insert(name) }
                                     })
                            .disabled(draft.random)
                            .opacity(draft.random ? 0.35 : 1)
                    }

                    section("Difficulty") {
                        DifficultyControl(settings: $draft, categories: model.bank.categories.filter { draft.selected.contains($0.name) })
                            .disabled(draft.random)
                            .opacity(draft.random ? 0.35 : 1)
                    }

                    section("Timer and answers") {
                        TimerControl(seconds: $draft.timerSeconds)
                        ShowAnswersToggle(isOn: $draft.showAnswers)
                    }

                    previewNote
                }
                .padding(22)
            }
            .background(Theme.bg)
            .navigationTitle("Edit game")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        model.applyEdit(draft)
                        dismiss()
                    }
                    .disabled(!draft.random && draft.selected.isEmpty)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            guard !loaded else { return }
            draft = model.session?.settings ?? model.settings
            loaded = true
        }
    }

    @ViewBuilder
    private var previewNote: some View {
        let current = model.session?.settings ?? model.settings
        if draft.picksDifferently(from: current) {
            let p = model.editPreview(draft)
            Label {
                if p.remaining == 0 {
                    Text("This is the last question, so only the timer change matters now.")
                } else if p.willShorten {
                    Text("This mix has only \(p.available) questions left, so the game gets shorter by \(p.remaining - p.available).")
                } else if p.willRepeat {
                    Text("This mix has \(p.unplayed) unplayed questions for the \(p.remaining) still to come, so some will be repeats.")
                } else {
                    Text("The \(p.remaining) questions still to come will be picked fresh from this mix.")
                }
            } icon: {
                Image(systemName: p.willRepeat || p.willShorten ? "exclamationmark.circle" : "checkmark.circle")
                    .foregroundStyle(p.willRepeat || p.willShorten ? Theme.amber : Theme.teal)
            }
            .font(Theme.body(14))
            .foregroundStyle(Theme.muted)
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(Theme.display(20, .bold)).foregroundStyle(Theme.text)
            content()
        }
    }
}

// MARK: - Tiebreaker

struct TiebreakerView: View {
    let model: AppModel
    var role: DisplayRole = .mirrored

    var body: some View {
        GeometryReader { geo in
            let s = scale(geo.size)
            let compact = geo.size.width < 600
            let revealed = model.tiebreak?.revealed ?? false
            VStack(spacing: max(14, 26 * s)) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("TIEBREAKER")
                            .font(Theme.body(max(13, 20 * s), .bold))
                            .tracking(5 * s)
                            .foregroundStyle(Theme.amber)
                        Text("Closest number wins")
                            .font(Theme.display(max(22, 40 * s), .heavy))
                            .foregroundStyle(Theme.text)
                    }
                    Spacer()
                    if role == .host { TVBadge() }
                    TimerRing(model: model)
                        .frame(width: max(60, 104 * s), height: max(60, 104 * s))
                }
                Text("Tied: " + model.tiebreakTeams.map(\.name).joined(separator: " · "))
                    .font(Theme.body(max(15, 24 * s), .semibold))
                    .foregroundStyle(Theme.teal)
                    .multilineTextAlignment(.center)
                Spacer(minLength: 0)
                Text(model.currentTiebreaker?.text ?? "")
                    .font(Theme.display(compact ? 28 : (role == .host ? 40 : 70) * s, .bold))
                    .foregroundStyle(Theme.text)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: 1400 * s)
                if role == .host && !revealed {
                    Text("Answer: \(model.currentTiebreaker?.display ?? "")")
                        .font(Theme.body(18, .semibold))
                        .foregroundStyle(Theme.teal)
                }
                if role != .room && !revealed {
                    Text("Each tied team writes down one number.")
                        .font(Theme.body(max(14, 20 * s)))
                        .foregroundStyle(Theme.muted)
                }
                AnswerReveal(answer: model.currentTiebreaker?.display ?? "", revealed: revealed, s: s, compact: compact)
                Spacer(minLength: 0)
                if role.showsControls { controls(s: s, compact: compact, revealed: revealed) }
            }
            .padding(.horizontal, max(16, 36 * s))
            .padding(.vertical, max(12, 28 * s))
        }
        .overlay(TimeUpBorder(model: model, lineWidth: role == .host ? 8 : 18))
    }

    @ViewBuilder
    private func controls(s: CGFloat, compact: Bool, revealed: Bool) -> some View {
        if !revealed {
            VStack(spacing: 12) {
                HStack(spacing: 14) {
                    StartTimerButton(model: model, size: max(16, 22 * s), compact: compact)
                    Button("Show Answer") { model.revealTiebreaker() }
                        .buttonStyle(ShowButtonStyle(size: max(18, 28 * s), shown: false, compact: compact))
                        .keyboardShortcut(.space, modifiers: [])
                }
                Button("Skip the tiebreaker: declare co-winners") { model.declareCoWinners() }
                    .font(Theme.body(max(13, 15 * s), .medium))
                    .foregroundStyle(Theme.muted)
                    .buttonStyle(.borderless)
            }
        } else {
            VStack(spacing: 12) {
                Text("Tap the team that came closest")
                    .font(Theme.body(max(14, 18 * s), .semibold))
                    .foregroundStyle(Theme.muted)
                FlowLayout(spacing: 10) {
                    ForEach(model.tiebreakTeams) { team in
                        Button(team.name) { model.awardTiebreaker(team.id) }
                            .buttonStyle(PrimaryButtonStyle(fill: Theme.teal, ink: Theme.tealInk, size: max(16, 22 * s)))
                    }
                }
                HStack(spacing: 12) {
                    Button("Still tied: another question") { model.anotherTiebreaker() }
                        .buttonStyle(GhostButtonStyle(size: max(14, 16 * s)))
                    Button("Declare co-winners") { model.declareCoWinners() }
                        .buttonStyle(GhostButtonStyle(size: max(14, 16 * s)))
                }
            }
        }
    }
}
