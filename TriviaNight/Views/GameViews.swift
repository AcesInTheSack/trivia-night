import SwiftUI

/// Which screen a view is drawing for.
enum DisplayRole {
    /// The host's device with nothing else connected, mirrored to the TV: the room sees the controls too.
    case mirrored
    /// The TV, when the app has a separate window on it: big type, no controls, answer only after Show Answer.
    case room
    /// The host's device while the TV shows the room view: private controls, answer always visible.
    case host

    var showsControls: Bool { self != .room }
}

// MARK: - Splash

struct SplashView: View {
    let model: AppModel
    var role: DisplayRole = .mirrored

    var body: some View {
        GeometryReader { geo in
            let s = scale(geo.size)
            ZStack(alignment: .topLeading) {
                ConfettiView()
                VStack(spacing: 0) {
                    Spacer()
                    Text("WELCOME, EVERYBODY")
                        .font(Theme.body(18 * s, .bold))
                        .tracking(5 * s)
                        .foregroundStyle(Theme.amber)
                        .padding(.bottom, 18 * s)
                    (Text("It’s ").foregroundStyle(Theme.text) + Text("Trivia").foregroundStyle(Theme.amber) + Text("\nNight.").foregroundStyle(Theme.text))
                        .font(Theme.display(130 * s, .heavy))
                        .multilineTextAlignment(.center)
                        .lineSpacing(-10 * s)
                        .minimumScaleFactor(0.5)
                    Text(model.teams.isEmpty
                         ? "Grab your team, find a pen, and get ready. Answers show up only when the host reveals them."
                         : "Find a pen and get ready. Answers show up only when the host reveals them, and every question is worth its difficulty in points.")
                        .font(Theme.body(26 * s))
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 900 * s)
                        .padding(.top, 26 * s)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { pills(s) }
                        VStack(spacing: 8) { pills(s) }
                    }
                    .padding(.top, 36 * s)
                    if !model.teams.isEmpty {
                        TeamLineup(teams: model.teams, size: 20 * s)
                            .padding(.top, 22 * s)
                    }
                    if role.showsControls {
                        Button("Start Match") { model.startMatch() }
                            .buttonStyle(PrimaryButtonStyle(size: 28 * s))
                            .keyboardShortcut(.return, modifiers: [])
                            .padding(.top, 36 * s)
                    }
                    Spacer()
                    CompanyCredit(size: max(13, 18 * s))
                        .padding(.bottom, 8 * s)
                }
                .padding(32)
                .frame(maxWidth: .infinity)

                if role.showsControls {
                    Button("← Setup") { model.cancelBeforeStart() }
                        .buttonStyle(GhostButtonStyle(size: 15))
                        .padding(20)
                }
            }
        }
    }

    @ViewBuilder
    private func pills(_ s: CGFloat) -> some View {
        Pill(text: "\(model.game.count) questions", size: 17 * s)
        Pill(text: categorySummary, size: 17 * s)
        Pill(text: "\(model.timerSeconds)-second timer", size: 17 * s)
    }

    private var categorySummary: String {
        let settings = model.session?.settings ?? model.settings
        if settings.random { return "Random mix" }
        let names = model.bank.categories.map(\.name).filter { settings.selected.contains($0) }
        if names.count <= 2 { return names.joined(separator: ", ") }
        return "\(names.prefix(2).joined(separator: ", ")) + \(names.count - 2) more"
    }
}

/// Team names in a row of chips, for the splash screen.
struct TeamLineup: View {
    let teams: [Team]
    var size: CGFloat = 18

    var body: some View {
        VStack(spacing: size * 0.5) {
            Text("TONIGHT’S TEAMS")
                .font(Theme.body(size * 0.7, .bold))
                .tracking(3)
                .foregroundStyle(Theme.dim)
            FlowLayout(spacing: size * 0.5) {
                ForEach(teams) { t in
                    Text(t.name)
                        .font(Theme.body(size, .semibold))
                        .foregroundStyle(Theme.teal)
                        .padding(.horizontal, size * 0.8)
                        .padding(.vertical, size * 0.35)
                        .background(Capsule().fill(Theme.teal.opacity(0.1)))
                        .overlay(Capsule().stroke(Theme.teal.opacity(0.35)))
                }
            }
            .frame(maxWidth: 1000)
        }
    }
}

/// Scales type with the screen so it reads well on a phone and on a TV via mirroring.
func scale(_ size: CGSize) -> CGFloat {
    let base = min(size.width / 1200, size.height / 800)
    return min(max(base, 0.42), 1.4)
}

// MARK: - Question slide (mirrored and TV)

enum GameSheet: String, Identifiable {
    case scores, jump, edit
    var id: String { rawValue }
}

struct GameView: View {
    let model: AppModel
    var role: DisplayRole = .mirrored
    @State private var sheet: GameSheet?

    var body: some View {
        GeometryReader { geo in
            let s = scale(geo.size)
            let compact = geo.size.width < 600
            VStack(spacing: 0) {
                topBar(s: s, compact: compact)
                ProgressBar(value: Double(model.index + 1) / Double(max(model.game.count, 1)))
                    .padding(.top, 14 * s)
                stage(s: s, compact: compact)
                if role.showsControls {
                    if !model.teams.isEmpty && model.revealed {
                        TeamAwardRow(model: model, size: max(14, 18 * s))
                            .padding(.bottom, max(10, 18 * s))
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    GameNavBar(model: model, s: s, compact: compact)
                }
            }
            .padding(.horizontal, max(16, 36 * s))
            .padding(.vertical, max(12, 28 * s))
            .animation(.easeOut(duration: 0.2), value: model.revealed)
        }
        .overlay(TimeUpBorder(model: model))
        .overlay {
            if role == .room && model.showScoresOnTV {
                ScoreboardView(model: model).transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.showScoresOnTV)
        .gameSheets(model: model, sheet: $sheet)
        .background { if role.showsControls { GameKeyboardShortcuts(model: model, sheet: $sheet) } }
        .onAppear { if role.showsControls && model.demoPanel == "scores" { sheet = .scores } }
    }

    @ViewBuilder
    private func topBar(s: CGFloat, compact: Bool) -> some View {
        if let q = model.current {
            HStack(alignment: .center, spacing: 14) {
                (Text("Question \(model.index + 1) ").foregroundStyle(Theme.text)
                 + Text("of \(model.game.count)").foregroundStyle(Theme.muted))
                    .font(Theme.display(max(18, 28 * s), .bold))
                    .fixedSize()
                if !compact { QuestionChips(question: q, scored: !model.teams.isEmpty, s: s) }
                Spacer(minLength: 8)
                if role.showsControls {
                    GameMenu(model: model, sheet: $sheet, size: max(13, 15 * s))
                }
                TimerRing(model: model)
                    .frame(width: max(64, 116 * s), height: max(64, 116 * s))
            }
            if compact {
                HStack(spacing: 8) { QuestionChips(question: q, scored: !model.teams.isEmpty, s: s); Spacer() }
                    .padding(.top, 10)
            }
        }
    }

    private func stage(s: CGFloat, compact: Bool) -> some View {
        VStack(spacing: max(24, 56 * s)) {
            Text(model.current?.text ?? "")
                .font(Theme.display(compact ? 30 : 76 * s, .bold))
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: 1500 * s)
                .id("q-\(model.index)")
                .transition(.opacity)

            AnswerReveal(answer: model.current?.answer ?? "", revealed: model.revealed, s: s, compact: compact)
        }
        .padding(.horizontal, compact ? 4 : 60 * s)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct QuestionChips: View {
    let question: Question
    var scored: Bool
    var s: CGFloat

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6 * max(s, 0.7)) {
                CategoryIcon(name: question.category, size: max(13, 18 * s))
                Text(question.category)
            }
            .font(Theme.body(max(12, 17 * s), .semibold))
            .foregroundStyle(Theme.amber)
            .padding(.horizontal, 14 * max(s, 0.7)).padding(.vertical, 6 * max(s, 0.7))
            .background(Capsule().fill(Theme.amber.opacity(0.12)))
            .overlay(Capsule().stroke(Theme.amber.opacity(0.35)))
            .lineLimit(1)
            .fixedSize()
            Text(scored ? "\(question.points) pts" : "Difficulty \(question.difficulty)")
                .font(Theme.body(max(12, 17 * s), .semibold))
                .foregroundStyle(scored ? Theme.text : Theme.muted)
                .padding(.horizontal, 14 * max(s, 0.7)).padding(.vertical, 6 * max(s, 0.7))
                .overlay(Capsule().stroke(Theme.line))
                .lineLimit(1)
                .fixedSize()
        }
    }
}

struct AnswerReveal: View {
    let answer: String
    let revealed: Bool
    var s: CGFloat
    var compact: Bool

    var body: some View {
        ZStack {
            if revealed {
                VStack(spacing: 8) {
                    Text("ANSWER")
                        .font(Theme.body(max(12, 18 * s), .bold))
                        .tracking(4)
                        .foregroundStyle(Theme.teal)
                    Text(answer)
                        .font(Theme.display(compact ? 32 : 72 * s, .heavy))
                        .foregroundStyle(Theme.teal)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.5)
                }
                .transition(.scale(scale: 0.9).combined(with: .opacity))
            } else {
                Text("ANSWER HIDDEN")
                    .font(Theme.body(max(14, 22 * s), .semibold))
                    .tracking(3)
                    .foregroundStyle(Theme.dim)
                    .padding(.horizontal, max(24, 44 * s))
                    .padding(.vertical, max(14, 24 * s))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18)
                            .stroke(Theme.line, style: StrokeStyle(lineWidth: 2, dash: [7, 6]))
                    )
            }
        }
        .frame(minHeight: max(80, 150 * s))
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: revealed)
    }
}

/// Previous · Start Timer · Show Answer · Next
struct GameNavBar: View {
    let model: AppModel
    var s: CGFloat
    var compact: Bool

    var body: some View {
        let fs = max(16, 22 * s)
        HStack(spacing: max(8, 16 * s)) {
            Button { model.previous() } label: {
                Label(compact ? "" : "Previous", systemImage: "chevron.left")
                    .labelStyle(NavLabelStyle(compact: compact))
            }
            .buttonStyle(NavButtonStyle(size: fs))
            .disabled(model.isFirst)
            .accessibilityLabel("Previous question")

            StartTimerButton(model: model, size: fs, compact: compact)

            Button(model.revealed ? "Answer shown" : "Show Answer") { model.reveal() }
                .buttonStyle(ShowButtonStyle(size: max(18, 28 * s), shown: model.revealed, compact: compact))
                .disabled(model.revealed)

            Button { model.next() } label: {
                Label(compact ? "" : (model.isLast ? "Finish" : "Next"), systemImage: "chevron.right")
                    .labelStyle(NavLabelStyle(compact: compact, iconTrailing: true))
            }
            .buttonStyle(NavButtonStyle(size: fs))
            .accessibilityLabel(model.isLast ? "Finish" : "Next question")
        }
    }
}

struct StartTimerButton: View {
    let model: AppModel
    var size: CGFloat
    var compact: Bool

    var body: some View {
        let running = model.timerStartedAt != nil
        Button { model.startTimer() } label: {
            Label(compact ? "" : (running ? "Restart" : "Start Timer"),
                  systemImage: running ? "arrow.counterclockwise" : "play.fill")
                .labelStyle(NavLabelStyle(compact: compact))
        }
        .buttonStyle(NavButtonStyle(size: size, accent: running ? nil : Theme.amber))
        .accessibilityLabel(running ? "Restart timer" : "Start timer")
    }
}

/// After Show Answer, tap each team that got it right. Tap again to undo.
struct TeamAwardRow: View {
    let model: AppModel
    var size: CGFloat = 18

    var body: some View {
        let points = model.current?.points ?? 0
        VStack(spacing: size * 0.5) {
            Text(model.canAward ? "Who got it? Tap each team for \(points) pts" : "Points locked in for this question")
                .font(Theme.body(size * 0.75, .semibold))
                .foregroundStyle(Theme.muted)
            FlowLayout(spacing: size * 0.5) {
                ForEach(model.teams) { team in
                    let on = model.isAwarded(team.id)
                    Button { model.toggleAward(team.id) } label: {
                        HStack(spacing: size * 0.4) {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            Text(team.name).lineLimit(1)
                            if on { Text("+\(points)").fontWeight(.heavy) }
                        }
                        .font(Theme.body(size, .semibold))
                        .foregroundStyle(on ? Theme.tealInk : Theme.text)
                        .padding(.horizontal, size * 0.9)
                        .padding(.vertical, size * 0.55)
                        .background(Capsule().fill(on ? Theme.teal : Theme.surface))
                        .overlay(Capsule().stroke(on ? Theme.teal : Theme.line, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .disabled(!model.canAward)
                    .opacity(model.canAward || on ? 1 : 0.5)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// The game menu: scores, jump, edit, rename, pause, finish.
struct GameMenu: View {
    let model: AppModel
    @Binding var sheet: GameSheet?
    var size: CGFloat = 15
    @State private var confirmFinish = false
    @State private var renaming = false
    @State private var newName = ""

    var body: some View {
        Menu {
            Button { sheet = .scores } label: { Label(model.teams.isEmpty ? "Teams & scores" : "Scores", systemImage: "list.number") }
            Button { sheet = .jump } label: { Label("Jump to question…", systemImage: "arrow.right.to.line") }
            Button { sheet = .edit } label: { Label("Edit game…", systemImage: "slider.horizontal.3") }
            Button {
                newName = model.session?.name ?? ""
                renaming = true
            } label: { Label("Rename game…", systemImage: "pencil") }
            Divider()
            Button { model.pauseAndSave() } label: { Label("Pause & save for later", systemImage: "pause.circle") }
            Button(role: .destructive) { confirmFinish = true } label: { Label("Finish game now", systemImage: "flag.checkered") }
        } label: {
            Label("Menu", systemImage: "ellipsis.circle")
                .labelStyle(.titleAndIcon)
                .font(Theme.body(size, .semibold))
                .foregroundStyle(Theme.muted)
                .padding(.horizontal, size * 1.0)
                .padding(.vertical, size * 0.7)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line, lineWidth: 1.5))
        }
        .alert("Finish this game now?", isPresented: $confirmFinish) {
            Button("Keep playing", role: .cancel) {}
            Button("Finish") { model.finishQuestions() }
        } message: {
            Text("Questions you haven’t reached are skipped, and the final standings go up. To stop for now and finish another time, use Pause & save instead.")
        }
        .alert("Rename this game", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { model.renameCurrent(newName) }
        } message: {
            Text("For example, “Tuesday league at the Brew Pub, week 3.”")
        }
    }
}

extension View {
    /// Scores, Jump and Edit Game, shared by the mirrored and host screens.
    func gameSheets(model: AppModel, sheet: Binding<GameSheet?>) -> some View {
        self
            .fullScreenCover(isPresented: Binding(get: { sheet.wrappedValue == .scores }, set: { if !$0 { sheet.wrappedValue = nil } })) {
                ScoresView(model: model)
            }
            .sheet(isPresented: Binding(get: { sheet.wrappedValue == .jump }, set: { if !$0 { sheet.wrappedValue = nil } })) {
                JumpView(model: model)
                    .presentationDetents([.medium])
            }
            .sheet(isPresented: Binding(get: { sheet.wrappedValue == .edit }, set: { if !$0 { sheet.wrappedValue = nil } })) {
                EditGameView(model: model)
            }
    }
}

/// Hardware keyboard or remote: arrows move, Space reveals, T starts the timer, S shows scores.
struct GameKeyboardShortcuts: View {
    let model: AppModel
    @Binding var sheet: GameSheet?

    var body: some View {
        ZStack {
            Button("") { model.next() }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("") { model.previous() }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { model.reveal() }.keyboardShortcut(.space, modifiers: [])
            Button("") { model.startTimer() }.keyboardShortcut("t", modifiers: [])
            Button("") { sheet = .scores }.keyboardShortcut("s", modifiers: [])
        }
        .opacity(0)
        .accessibilityHidden(true)
    }
}

struct NavLabelStyle: LabelStyle {
    var compact: Bool
    var iconTrailing = false
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            if iconTrailing && !compact { configuration.title }
            configuration.icon.font(.system(size: 18, weight: .heavy))
            if !iconTrailing && !compact { configuration.title }
        }
    }
}

struct NavButtonStyle: ButtonStyle {
    var size: CGFloat
    var accent: Color? = nil
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.body(size, .bold))
            .foregroundStyle(accent ?? Theme.text)
            .lineLimit(1)
            .padding(.horizontal, size * 1.1)
            .padding(.vertical, size * 0.8)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(configuration.isPressed ? Color(hex: 0x222852) : Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(accent?.opacity(0.6) ?? Theme.line, lineWidth: 1.5))
            .opacity(isEnabled ? 1 : 0.3)
    }
}

struct ShowButtonStyle: ButtonStyle {
    var size: CGFloat
    var shown: Bool
    var compact: Bool = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.display(size, .heavy))
            .foregroundStyle(shown ? Theme.teal : Theme.tealInk)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, size * (compact ? 0.8 : 1.6))
            .padding(.vertical, size * 0.75)
            .frame(minWidth: compact ? nil : size * 8)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(shown ? Color.clear : (configuration.isPressed ? Color(hex: 0x78E0D2) : Theme.teal)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(shown ? Theme.teal.opacity(0.35) : Theme.teal, lineWidth: 1.5))
    }
}

struct ProgressBar: View {
    var value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.line)
                Capsule().fill(Theme.amber).frame(width: g.size.width * value)
                    .animation(.easeOut(duration: 0.3), value: value)
            }
        }
        .frame(height: 4)
    }
}

/// Countdown ring. Sits full until the host taps Start Timer.
struct TimerRing: View {
    let model: AppModel

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.05, paused: model.timerStartedAt == nil)) { ctx in
            let total = Double(model.timerSeconds)
            let remaining = model.timeRemaining(at: ctx.date)
            let paused = model.timerStartedAt == nil
            let fraction = total > 0 ? remaining / total : 0
            let done = remaining <= 0
            let warn = !done && remaining <= min(10, total * 0.25)
            let color = done ? Theme.red : (warn ? Theme.amber : Theme.teal)
            GeometryReader { g in
                let lw = g.size.width * 0.08
                ZStack {
                    Circle().stroke(Theme.line, lineWidth: lw)
                    Circle()
                        .trim(from: 0, to: fraction)
                        .stroke(color.opacity(paused ? 0.55 : 1), style: StrokeStyle(lineWidth: lw, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(Int(remaining.rounded(.up)))")
                        .font(Theme.display(g.size.width * 0.38))
                        .monospacedDigit()
                        .foregroundStyle(done ? Theme.red : (paused ? Theme.muted : Theme.text))
                }
                .padding(lw / 2)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(model.timerStartedAt == nil ? "Timer ready, \(model.timerSeconds) seconds" : "Time remaining")
    }
}

/// When time runs out, the edge of the screen pulses red a few times (slowly, well under
/// three flashes a second), then stays lit until the host shows the answer or moves on.
struct TimeUpBorder: View {
    let model: AppModel
    var lineWidth: CGFloat = 18

    var body: some View {
        let active = model.timerStartedAt != nil && !answerShowing
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active)) { ctx in
            if active, let up = model.timeUpAt(ctx.date) {
                let t = ctx.date.timeIntervalSince(up)
                // 1.25 pulses a second for three pulses (2.4 s), then steady.
                let level = t < 2.4 ? 0.25 + 0.75 * (0.5 + 0.5 * cos(2 * Double.pi * 1.25 * t)) : 1.0
                Rectangle()
                    .strokeBorder(Theme.red, lineWidth: lineWidth)
                    .opacity(level)
                    .ignoresSafeArea()
            } else {
                Color.clear
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var answerShowing: Bool {
        model.screen == .tiebreaker ? (model.tiebreak?.revealed ?? false) : model.revealed
    }
}

// MARK: - End

struct EndView: View {
    let model: AppModel
    var role: DisplayRole = .mirrored

    var body: some View {
        GeometryReader { geo in
            let s = scale(geo.size)
            ZStack {
                ConfettiView()
                VStack(spacing: 0) {
                    Text("THAT’S THE LAST QUESTION")
                        .font(Theme.body(18 * s, .bold))
                        .tracking(5 * s)
                        .foregroundStyle(Theme.amber)
                        .padding(.bottom, 14 * s)
                    (Text("That’s a ").foregroundStyle(Theme.text) + Text("wrap.").foregroundStyle(Theme.amber))
                        .font(Theme.display((model.teams.isEmpty ? 120 : 84) * s, .heavy))
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.5)
                    if model.teams.isEmpty {
                        Text("Pens down. Time to tally the scores. Thanks for playing!")
                            .font(Theme.body(26 * s))
                            .foregroundStyle(Theme.muted)
                            .multilineTextAlignment(.center)
                            .padding(.top, 24 * s)
                    } else {
                        winnerBanner(s)
                            .padding(.top, 14 * s)
                        StandingsList(model: model, rows: Array(model.standings.prefix(geo.size.height > 700 ? 8 : 5)), size: 26 * s)
                            .frame(maxWidth: 820 * max(s, 0.8))
                            .padding(.top, 20 * s)
                    }
                    if role.showsControls {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 14) { buttons(s) }
                            VStack(spacing: 12) { buttons(s) }
                        }
                        .padding(.top, 34 * s)
                    }
                }
                .padding(32)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func winnerBanner(_ s: CGFloat) -> some View {
        let w = model.winners
        if !w.isEmpty {
            HStack(spacing: 12 * s) {
                Image(systemName: "trophy.fill").foregroundStyle(Theme.amber)
                Text(w.count == 1 ? "\(w[0].name) wins!" : "Co-winners: \(w.map(\.name).joined(separator: " & "))")
                    .foregroundStyle(Theme.text)
                    .multilineTextAlignment(.center)
            }
            .font(Theme.display(44 * s, .heavy))
            .minimumScaleFactor(0.5)
        }
    }

    @ViewBuilder
    private func buttons(_ s: CGFloat) -> some View {
        Button("◀  Back to last question") { model.reviewLast() }
            .buttonStyle(GhostButtonStyle(size: max(15, 18 * s)))
        Button("New game setup") { model.newGameSetup() }
            .buttonStyle(GhostButtonStyle(size: max(15, 18 * s)))
        Button(model.teams.isEmpty ? "Play again with new questions" : "Play again, same teams") { model.playAgain() }
            .buttonStyle(PrimaryButtonStyle(size: max(17, 22 * s)))
    }
}

// MARK: - TV idle

/// What the TV shows while the host is on the setup screen.
struct RoomIdleView: View {
    var body: some View {
        GeometryReader { geo in
            let s = scale(geo.size)
            ZStack {
                ConfettiView()
                VStack(spacing: 28 * s) {
                    Spacer()
                    Wordmark(size: 84 * s)
                    Text("Grab your team and a pen. We’re starting soon.")
                        .font(Theme.body(30 * s))
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                    Spacer()
                    CompanyCredit(size: max(13, 18 * s))
                        .padding(.bottom, 24 * s)
                }
                .padding(32)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Lays children out in rows, wrapping to the next row when one fills up.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(proposal: proposal, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(proposal: ProposedViewSize(width: bounds.width, height: nil), subviews: subviews)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX + (bounds.width - row.width) / 2   // centered rows
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(proposal: ProposedViewSize, subviews: Subviews) -> [Row] {
        let maxWidth = proposal.width ?? .infinity
        var rows: [Row] = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            let needed = rows[rows.count - 1].items.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > maxWidth && !rows[rows.count - 1].items.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.items.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.items.append(i)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.items.isEmpty }
    }
}
