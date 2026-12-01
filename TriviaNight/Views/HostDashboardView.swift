import SwiftUI

/// The host's control room, one tap from any question: standings and corrections, teams,
/// grading, game settings, jump, pause and finish. "Back to question" returns to the same
/// question, answer hidden state and timer untouched.
struct HostDashboardView: View {
    let model: AppModel
    /// Closes the dashboard, then runs an action that leaves the question (grading, pause, finish).
    let leave: (@escaping () -> Void) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var jumpText = ""
    @State private var confirmFinish = false
    @State private var renaming = false
    @State private var newName = ""
    @FocusState private var jumpFocused: Bool

    var body: some View {
        ZStack {
            BackgroundView()
            GeometryReader { geo in
                let wide = geo.size.width > 820
                VStack(spacing: 0) {
                    header
                        .padding(.bottom, 14)
                    ScrollView {
                        if wide {
                            HStack(alignment: .top, spacing: 18) {
                                standingsCard.frame(maxWidth: .infinity)
                                VStack(spacing: 14) { roundCard; gameCard }
                                    .frame(width: min(400, geo.size.width * 0.4))
                            }
                        } else {
                            VStack(spacing: 14) { roundCard; standingsCard; gameCard }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .frame(maxWidth: 1200)
                .frame(maxWidth: .infinity)
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $editing) { EditGameView(model: model) }
        .alert("Finish this game now?", isPresented: $confirmFinish) {
            Button("Keep playing", role: .cancel) {}
            Button("Finish") { leave { model.finishGameNow() } }
        } message: {
            Text(model.teams.isEmpty
                 ? "Questions you haven’t reached are skipped. To stop for now and finish another time, use Pause & save instead."
                 : "Questions you haven’t reached are skipped. You’ll grade this round first, then the final standings go up. To stop for now and finish another time, use Pause & save instead.")
        }
        .alert("Rename this game", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { model.renameCurrent(newName) }
        } message: {
            Text("For example, “Tuesday league at the Brew Pub, week 3.”")
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("HOST DASHBOARD")
                    .font(Theme.body(12, .bold))
                    .tracking(3)
                    .foregroundStyle(Theme.amber)
                Button {
                    newName = model.session?.name ?? ""
                    renaming = true
                } label: {
                    HStack(spacing: 6) {
                        Text(model.session?.name ?? "This game")
                            .font(Theme.display(24, .heavy))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Image(systemName: "pencil")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityHint("Rename this game")
                Text(subtitle)
                    .font(Theme.body(14))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 8)
            Button { dismiss() } label: {
                Label("Back to question", systemImage: "arrow.uturn.left")
                    .lineLimit(1)
                    .fixedSize()
            }
            .buttonStyle(PrimaryButtonStyle(size: 16))
            .keyboardShortcut(.escape, modifiers: [])
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let v = model.session?.venueName { parts.append(v) }
        parts.append("Question \(model.index + 1) of \(model.game.count)")
        if model.rounds.count > 1 { parts.append("Round \(model.currentRound + 1) of \(model.rounds.count)") }
        return parts.joined(separator: " · ")
    }

    // MARK: Round

    private var roundCard: some View {
        HostCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("This round").font(Theme.display(18, .bold)).foregroundStyle(Theme.text)
                let left = model.currentRoundRange.upperBound - model.index - 1
                Text(left == 0
                     ? (model.scorecardAtRoundEnd ? "On the last question of the round. Next brings up the scorecard." : "On the last question.")
                     : "\(left) more \(left == 1 ? "question" : "questions") before the scorecard.")
                    .font(Theme.body(14)).foregroundStyle(Theme.muted)
                if !model.teams.isEmpty {
                    Button {
                        leave { model.openScorecard() }
                    } label: {
                        Label("Grade this round so far", systemImage: "checklist").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(GhostButtonStyle(size: 15))
                }
                if model.hostScreenActive {
                    Toggle(isOn: Binding(get: { model.showScoresOnTV }, set: { model.showScoresOnTV = $0 })) {
                        Label("Show the standings on the TV", systemImage: "tv")
                            .font(Theme.body(15, .semibold))
                            .foregroundStyle(Theme.text)
                    }
                    .tint(Theme.teal)
                }
            }
        }
    }

    // MARK: Standings

    private var standingsCard: some View {
        HostCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Scores").font(Theme.display(18, .bold)).foregroundStyle(Theme.text)
                    Spacer()
                    Text("− / + to correct a score · tap a name to rename")
                        .font(Theme.body(12))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                StandingsEditor(model: model, size: 20)
            }
        }
    }

    // MARK: Game controls

    private var gameCard: some View {
        HostCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Game").font(Theme.display(18, .bold)).foregroundStyle(Theme.text)
                HStack(spacing: 10) {
                    TextField("Go to question #", text: $jumpText)
                        .keyboardType(.numberPad)
                        .font(Theme.body(16))
                        .monospacedDigit()
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.bg))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
                        .focused($jumpFocused)
                        .onSubmit(jump)
                    Button("Go", action: jump)
                        .buttonStyle(GhostButtonStyle(size: 15))
                        .disabled(jumpNumber == nil)
                }
                Text("1 to \(model.game.count). The answer starts hidden.")
                    .font(Theme.body(12)).foregroundStyle(Theme.dim)
                Button { editing = true } label: {
                    Label("Edit game: categories, difficulty, timer", systemImage: "slider.horizontal.3")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(GhostButtonStyle(size: 15))
                Divider().overlay(Theme.line)
                Button {
                    leave { model.pauseAndSave() }
                } label: {
                    Label("Pause & save for later", systemImage: "pause.circle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(GhostButtonStyle(size: 15))
                Button { confirmFinish = true } label: {
                    Label("Finish game now", systemImage: "flag.checkered")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(Theme.red)
                }
                .buttonStyle(GhostButtonStyle(size: 15))
            }
        }
    }

    private var jumpNumber: Int? {
        guard let n = Int(jumpText.trimmingCharacters(in: .whitespaces)), (1...max(1, model.game.count)).contains(n) else { return nil }
        return n
    }

    private func jump() {
        guard let n = jumpNumber else { return }
        model.jump(to: n)
        jumpText = ""
        dismiss()
    }
}

/// Standings with − / + corrections, rename by tapping a name, and add a team.
/// Used by the host dashboard and the full-screen Scores view.
struct StandingsEditor: View {
    let model: AppModel
    var size: CGFloat = 22
    @State private var newTeam = ""
    @State private var renaming: Team?
    @State private var renameText = ""

    var body: some View {
        VStack(spacing: 10) {
            if model.teams.isEmpty {
                Text("No teams in this game yet. Add one below and it can be checked off on the next scorecard.")
                    .font(Theme.body(15))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(model.standings) { row in
                HStack(spacing: 12) {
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
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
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
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.bg))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(row.rank == 1 ? Theme.amber.opacity(0.5) : Theme.line))
            }
            HStack(spacing: 10) {
                TextField("Add a team", text: $newTeam)
                    .textFieldStyle(.plain)
                    .font(Theme.body(16))
                    .autocorrectionDisabled()
                    .padding(11)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Theme.bg))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
                    .submitLabel(.done)
                    .onSubmit(add)
                Button("Add", action: add)
                    .buttonStyle(GhostButtonStyle(size: 15))
                    .disabled(newTeam.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.top, 4)
        }
        .alert("Rename team", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Team name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") { if let t = renaming { model.renameGameTeam(t.id, to: renameText) } }
        }
    }

    private func add() {
        model.addTeamToGame(newTeam)
        newTeam = ""
    }
}
