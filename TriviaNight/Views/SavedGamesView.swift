import SwiftUI

/// Every saved game: unfinished ones to pick back up, and finished ones with their final standings.
struct SavedGamesView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: GameSession?
    @State private var renameText = ""

    var body: some View {
        NavigationStack {
            List {
                if model.unfinishedGames.isEmpty && model.finishedGames.isEmpty {
                    Text("No saved games yet. Games save themselves as you play.")
                        .foregroundStyle(Theme.muted)
                        .listRowBackground(Theme.bg2)
                }
                if !model.unfinishedGames.isEmpty {
                    Section {
                        ForEach(model.unfinishedGames) { game in
                            Button {
                                model.resume(game.id)
                                dismiss()
                            } label: {
                                SavedGameRow(model: model, game: game)
                            }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .trailing) { rowActions(game) }
                            .contextMenu { rowActions(game) }
                            .listRowBackground(Theme.bg2)
                        }
                    } header: {
                        Text("Unfinished")
                    } footer: {
                        Text("Tap a game to pick up where it stopped. The answer starts hidden and the timer starts full.")
                    }
                }
                if !model.finishedGames.isEmpty {
                    Section {
                        ForEach(model.finishedGames) { game in
                            NavigationLink {
                                FinishedGameView(model: model, game: game)
                            } label: {
                                SavedGameRow(model: model, game: game)
                            }
                            .swipeActions(edge: .trailing) { rowActions(game) }
                            .contextMenu { rowActions(game) }
                            .listRowBackground(Theme.bg2)
                        }
                    } header: {
                        Text("Finished")
                    } footer: {
                        Text("The last \(SavedGamesStore.finishedLimit) finished games are kept, then the oldest are removed.")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle("Saved Games")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
        .alert("Rename game", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") { if let g = renaming { model.renameSaved(g.id, to: renameText) } }
        }
    }

    @ViewBuilder
    private func rowActions(_ game: GameSession) -> some View {
        Button(role: .destructive) { model.deleteSaved(game.id) } label: { Label("Delete", systemImage: "trash") }
        Button {
            renameText = game.name
            renaming = game
        } label: { Label("Rename", systemImage: "pencil") }
        .tint(Theme.amber)
    }
}

struct SavedGameRow: View {
    let model: AppModel
    let game: GameSession

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(game.name)
                .font(Theme.body(17, .semibold))
                .foregroundStyle(Theme.text)
            HStack(spacing: 8) {
                if let venue = game.venueName { Text(venue); Text("·") }
                Text(progress)
                Text("·")
                Text(game.lastPlayedAt, format: .relative(presentation: .named))
            }
            .font(Theme.body(14))
            .foregroundStyle(Theme.muted)
            if let leader {
                Label(leader, systemImage: game.isFinished ? "trophy" : "chart.bar")
                    .font(Theme.body(14, .medium))
                    .foregroundStyle(game.isFinished ? Theme.amber : Theme.teal)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private var progress: String {
        switch game.phase {
        case .splash: return "Not started · \(game.questionIDs.count) questions"
        case .playing: return "Question \(game.index + 1) of \(game.questionIDs.count)"
        case .grading: return "Grading a round"
        case .tiebreaker: return "In a tiebreaker"
        case .finished: return "\(game.questionIDs.count) questions"
        }
    }

    private var leader: String? {
        let rows = game.standings(points: model.points(for:))
        guard let top = rows.first else { return nil }
        if game.isFinished, let w = game.tiebreakWinner, let t = game.teams.first(where: { $0.id == w }) {
            return "\(t.name) won, \(top.score)"
        }
        let tied = rows.filter { $0.score == top.score }
        if tied.count > 1 { return (game.isFinished ? "Co-winners: " : "Tied: ") + tied.map(\.team.name).joined(separator: ", ") + ", \(top.score)" }
        return game.isFinished ? "\(top.team.name) won, \(top.score)" : "\(top.team.name), \(top.score)"
    }
}

struct FinishedGameView: View {
    let model: AppModel
    let game: GameSession

    var body: some View {
        let rows = game.standings(points: model.points(for:))
        List {
            Section("Final standings") {
                if rows.isEmpty {
                    Text("Played without teams.").foregroundStyle(Theme.muted)
                }
                ForEach(rows) { row in
                    HStack {
                        Text("\(row.rank).").foregroundStyle(Theme.muted).monospacedDigit()
                        Text(row.team.name).foregroundStyle(Theme.text)
                        if row.team.id == game.tiebreakWinner {
                            Text("tiebreaker").font(.caption).foregroundStyle(Theme.amber)
                        }
                        Spacer()
                        Text("\(row.score)").font(Theme.display(18)).foregroundStyle(Theme.teal).monospacedDigit()
                    }
                }
            }
            .listRowBackground(Theme.bg2)
            Section("Game") {
                LabeledContent("Questions", value: "\(game.questionIDs.count)")
                LabeledContent("Mix", value: game.settings.random ? "Random" : "\(game.settings.selected.count) categories")
                if let done = game.finishedAt {
                    LabeledContent("Finished") { Text(done, format: .dateTime.weekday().month().day().hour().minute()) }
                }
            }
            .listRowBackground(Theme.bg2)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle(game.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Shown on launch when the app was closed in the middle of a game.
struct ResumeCard: View {
    let model: AppModel
    let game: GameSession
    @Binding var showSaved: Bool

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
                .onTapGesture { model.dismissResumeOffer() }
            VStack(alignment: .leading, spacing: 16) {
                Text("Resume game?")
                    .font(Theme.display(30, .heavy))
                    .foregroundStyle(Theme.text)
                SavedGameRow(model: model, game: game)
                Text("The app closed in the middle of this game. Everything up to the last tap was saved.")
                    .font(Theme.body(15))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 10) {
                    Button { model.resume(game.id) } label: {
                        Text("Resume").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryButtonStyle(size: 20))
                    .keyboardShortcut(.return, modifiers: [])
                    HStack(spacing: 10) {
                        Button {
                            model.dismissResumeOffer()
                            showSaved = true
                        } label: { Text("Saved Games").frame(maxWidth: .infinity) }
                        .buttonStyle(GhostButtonStyle(size: 16))
                        Button { model.dismissResumeOffer() } label: {
                            Text("Start new game").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(GhostButtonStyle(size: 16))
                    }
                }
                .padding(.top, 4)
            }
            .padding(26)
            .frame(maxWidth: 480)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Theme.bg2))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Theme.line))
            .padding(24)
        }
    }
}
