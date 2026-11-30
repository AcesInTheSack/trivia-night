import SwiftUI

/// End of a round. The host reads each answer and checks off the teams that got it.
/// On the TV it's the round's answers in big type, without the checkboxes.
struct ScorecardView: View {
    let model: AppModel
    var role: DisplayRole = .mirrored

    private var questions: [Question] { model.gradingQuestions }
    private var roundNumber: Int { (model.gradingRound ?? 0) + 1 }
    private var hasTeams: Bool { !model.teams.isEmpty }

    var body: some View {
        GeometryReader { geo in
            let s = scale(geo.size)
            VStack(spacing: 0) {
                header(s)
                    .padding(.bottom, max(10, 18 * s))
                if role == .room {
                    roomList(s, width: geo.size.width)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(Array(questions.enumerated()), id: \.element.id) { i, q in
                                row(q, number: firstNumber + i)
                            }
                        }
                        .frame(maxWidth: 1000)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 8)
                    }
                    .scrollIndicators(.hidden)
                    footer
                        .padding(.top, 12)
                }
            }
            .padding(.horizontal, max(16, 36 * s))
            .padding(.vertical, max(12, 28 * s))
        }
    }

    private var firstNumber: Int {
        guard let r = model.gradingRound, model.rounds.indices.contains(r) else { return 1 }
        return model.rounds[r].lowerBound + 1
    }

    private var title: String {
        let rounds = model.rounds.count
        let name = rounds > 1 ? "Round \(roundNumber)" : "This round"
        return hasTeams ? "\(name) scorecard" : "\(name) answers"
    }

    @ViewBuilder
    private func header(_ s: CGFloat) -> some View {
        VStack(spacing: 6) {
            Text(model.rounds.count > 1 ? "END OF ROUND \(roundNumber) OF \(model.rounds.count)" : "PENS DOWN")
                .font(Theme.body(max(12, 18 * s), .bold))
                .tracking(4 * max(s, 0.6))
                .foregroundStyle(Theme.amber)
            Text(title)
                .font(Theme.display(max(26, 52 * s), .heavy))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if role != .room {
                Text(hasTeams ? "Read each answer, then tap every team that got it right. Each question is worth its points."
                              : "Read the answers out to the room.")
                    .font(Theme.body(15))
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func row(_ q: Question, number: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(number)")
                    .font(Theme.display(16, .heavy))
                    .foregroundStyle(Theme.amberInk)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Theme.amber))
                VStack(alignment: .leading, spacing: 4) {
                    Text(q.text)
                        .font(Theme.body(15))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(q.answer)
                        .font(Theme.display(21, .bold))
                        .foregroundStyle(Theme.teal)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Text("\(q.points) pts")
                    .font(Theme.body(14, .semibold))
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .overlay(Capsule().stroke(Theme.line))
                    .fixedSize()
            }
            if hasTeams {
                FlowLayout(spacing: 8) {
                    ForEach(model.teams) { team in
                        let on = model.isGraded(team.id, q.id)
                        Button { model.toggleGrade(team.id, q.id) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: on ? "checkmark.square.fill" : "square")
                                Text(team.name).lineLimit(1)
                            }
                            .font(Theme.body(15, .semibold))
                            .foregroundStyle(on ? Theme.tealInk : Theme.text)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(on ? Theme.teal : Theme.surface))
                            .overlay(Capsule().stroke(on ? Theme.teal : Theme.line, lineWidth: 1.5))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(team.name) got question \(number)")
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.bg2))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line))
    }

    @ViewBuilder
    private var footer: some View {
        VStack(spacing: 12) {
            if hasTeams {
                FlowLayout(spacing: 8) {
                    ForEach(model.teams) { team in
                        Text("\(team.name)  +\(model.roundScore(team.id))")
                            .font(Theme.body(14, .semibold))
                            .foregroundStyle(Theme.text)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Capsule().fill(Theme.surface))
                    }
                }
            }
            Button(doneLabel) { model.finishGrading() }
                .buttonStyle(PrimaryButtonStyle(size: 20))
                .keyboardShortcut(.return, modifiers: [])
        }
    }

    private var doneLabel: String {
        guard let s = model.session else { return "Done" }
        if let back = s.gradingReturnIndex { return "Done: back to question \(back + 1)" }
        if s.gradingFinishes == true || (model.gradingRound ?? 0) >= model.rounds.count - 1 {
            return hasTeams ? "Done: final scores" : "Done"
        }
        return "Done: start round \(roundNumber + 1)"
    }

    /// TV: the round's answers, two columns when there are many.
    private func roomList(_ s: CGFloat, width: CGFloat) -> some View {
        let twoColumns = questions.count > 6 && width > 700
        let cols = twoColumns ? [GridItem(.flexible(), spacing: 24 * s), GridItem(.flexible(), spacing: 24 * s)] : [GridItem(.flexible())]
        let size = max(16, (twoColumns ? 26 : 32) * s)
        return LazyVGrid(columns: cols, alignment: .leading, spacing: 14 * s) {
            ForEach(Array(questions.enumerated()), id: \.element.id) { i, q in
                HStack(alignment: .firstTextBaseline, spacing: size * 0.6) {
                    Text("\(firstNumber + i)")
                        .font(Theme.display(size * 0.8, .heavy))
                        .foregroundStyle(Theme.amber)
                        .frame(minWidth: size * 1.4, alignment: .trailing)
                    Text(q.answer)
                        .font(Theme.display(size, .bold))
                        .foregroundStyle(Theme.teal)
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                    Spacer(minLength: 4)
                    Text("\(q.points)")
                        .font(Theme.body(size * 0.55, .semibold))
                        .foregroundStyle(Theme.muted)
                }
            }
        }
        .frame(maxWidth: 1600 * s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
