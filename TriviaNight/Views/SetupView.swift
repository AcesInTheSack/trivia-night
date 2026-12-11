import SwiftUI

struct SetupView: View {
    @Bindable var model: AppModel
    @State private var confirmReset = false
    @State private var showSaved = false
    @State private var showQuestions = false

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                HostModeCard(model: model)
                StepCard(number: 1, title: "Venue and teams",
                         hint: "Pick where you’re playing. Each venue keeps its own regular teams, and teams that played at another venue are suggested as you type. Skip teams to keep score on paper.") {
                    VStack(alignment: .leading, spacing: 16) {
                        VenuePicker(model: model)
                        TeamsEditor(model: model)
                    }
                }
                .id("teams")
                StepCard(number: 2, title: "Pick your categories",
                         hint: "Choose as many as you like. Questions rotate through the categories you pick.",
                         trailing: AnyView(categoryTools)) {
                    categories
                }
                .disabled(model.settings.random)
                .opacity(model.settings.random ? 0.4 : 1)
                StepCard(number: 3, title: "Questions and rounds",
                         hint: "Questions you’ve already played are saved for last, so nothing repeats until the unplayed ones run out. At the end of each round, the scorecard comes up for checking answers.") {
                    VStack(alignment: .leading, spacing: 18) {
                        countControl
                        RoundLengthPicker(roundLength: $model.settings.roundLength)
                    }
                }
                StepCard(number: 4, title: "How challenging?",
                         hint: "Questions land near the level you pick, some a step or two easier or harder. Each one is worth its difficulty in points.") {
                    DifficultyControl(settings: $model.settings, categories: model.selectedCategories)
                }
                .disabled(model.settings.random)
                .opacity(model.settings.random ? 0.4 : 1)
                StepCard(number: 5, title: "Timer and answers",
                         hint: "Each question waits with the clock full so you can read it aloud. Tap Start Timer to begin the countdown; the screen’s edge flashes when time is up.") {
                    VStack(alignment: .leading, spacing: 18) {
                        TimerControl(seconds: $model.settings.timerSeconds)
                        ShowAnswersToggle(isOn: $model.settings.showAnswers)
                    }
                }
                RandomCard(model: model)
            }
            .frame(maxWidth: 980)
            .padding(.horizontal, 20)
            .padding(.top, 28)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .onAppear { if model.demoPanel == "teams" { proxy.scrollTo("teams", anchor: .top) } }
        }
        .safeAreaInset(edge: .bottom) { launchBar }
        .sheet(isPresented: $showSaved) { SavedGamesView(model: model) }
        .sheet(isPresented: $showQuestions) { YourQuestionsView(model: model) }
        .overlay {
            if let offer = model.resumeOffer {
                ResumeCard(model: model, game: offer, showSaved: $showSaved)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.resumeOffer?.id)
        .onAppear {
            if model.demoPanel == "saved" { showSaved = true }
            if model.demoPanel == "questions" { showQuestions = true }
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            PresentedBy()
                .padding(.bottom, 6)
            // Side by side when there's room; otherwise Saved Games drops below the wordmark.
            // The wordmark never wraps; on a very narrow screen it shrinks a little.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    Wordmark(size: 44).fixedSize()
                    Spacer(minLength: 12)
                    savedButton
                }
                VStack(alignment: .leading, spacing: 12) {
                    Wordmark(size: 44).fixedSize()
                    savedButton
                }
                VStack(alignment: .leading, spacing: 12) {
                    Wordmark(size: 34).fixedSize()
                    savedButton
                }
            }
            Text("Set up tonight’s game, then put it on the TV.")
                .font(Theme.body(17))
                .foregroundStyle(Theme.muted)
        }
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var savedButton: some View {
        if model.hasSavedGames {
            Button { showSaved = true } label: {
                Label("Saved Games", systemImage: "tray.full")
                    .lineLimit(1)
                    .fixedSize()
            }
            .buttonStyle(GhostButtonStyle(size: 15))
        }
    }

    // MARK: Step 2

    private var categoryTools: some View {
        HStack(spacing: 4) {
            Button("All") { model.selectAll() }
            Button("Clear") { model.clearAll() }
        }
        .font(Theme.body(14, .medium))
        .foregroundStyle(Theme.muted)
        .buttonStyle(.borderless)
    }

    private var categories: some View {
        VStack(alignment: .leading, spacing: 12) {
            CategoryGrid(bank: model.bank,
                         isOn: { model.settings.selected.contains($0) },
                         toggle: { model.toggle($0) })
            HStack {
                Text(model.settings.selected.isEmpty
                     ? "Pick at least one category to start."
                     : "\(model.settings.selected.count) of \(model.bank.categories.count) selected")
                    .font(Theme.body(14))
                    .foregroundStyle(Theme.muted)
                Spacer(minLength: 8)
                Button { showQuestions = true } label: {
                    Label(model.customQuestions.isEmpty ? "Add your own questions" : "Your questions (\(model.customQuestions.count))",
                          systemImage: "square.and.arrow.down")
                }
                .font(Theme.body(14, .semibold))
                .foregroundStyle(Theme.amber)
                .buttonStyle(.borderless)
            }
        }
    }

    // MARK: Step 3

    private var countControl: some View {
        let count = Binding<Int>(get: { model.settings.questionCount }, set: { model.setQuestionCount($0) })
        let n = model.settings.selected.count
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 18) {
                HStack(spacing: 6) {
                    stepButton("minus") { model.setQuestionCount(model.settings.questionCount - 1) }
                    Text("\(model.settings.questionCount)")
                        .font(Theme.display(32))
                        .monospacedDigit()
                        .frame(minWidth: 70)
                    stepButton("plus") { model.setQuestionCount(model.settings.questionCount + 1) }
                }
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.bg2))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
                Text(model.settings.random ? "Random mix from all \(model.bank.categories.count) categories"
                     : n == 0 ? "Pick categories first" : "Up to \(model.maxQuestions) with \(n) \(n == 1 ? "category" : "categories")")
                    .font(Theme.body(14))
                    .foregroundStyle(Theme.muted)
            }
            if model.maxQuestions > 1 {
                Slider(value: count.asDouble, in: 1...Double(model.maxQuestions), step: 1)
                    .tint(Theme.amber)
            }
            historyRow
        }
    }

    private var historyRow: some View {
        let unplayed = model.unplayedInSelection
        let low = model.canStart && unplayed < model.settings.questionCount
        return HStack(spacing: 12) {
            Image(systemName: low ? "exclamationmark.circle" : "checkmark.circle")
                .foregroundStyle(low ? Theme.amber : Theme.teal)
            Text(!model.canStart
                 ? "\(model.totalQuestions.formatted()) questions in the bank"
                 : "\(unplayed.formatted()) not played yet \(model.settings.random ? "in the whole bank" : "in these categories")"
                   + (low ? " · some repeats this game" : ""))
                .font(Theme.body(14))
                .foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            if model.playedCount > 0 {
                Button("Reset played history") { confirmReset = true }
                    .font(Theme.body(14, .medium))
                    .foregroundStyle(Theme.muted)
                    .buttonStyle(.borderless)
            }
        }
        .alert("Reset played history?", isPresented: $confirmReset) {
            Button("Cancel", role: .cancel) {}
            Button("Reset", role: .destructive) { model.resetHistory() }
        } message: {
            Text("The app has shown \(model.playedCount.formatted()) questions so far. Resetting lets all of them come up again.")
        }
    }

    private func stepButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .bold))
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.surface))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.text)
    }

    // MARK: Launch bar

    private var launchBar: some View {
        HStack(spacing: 16) {
            Text(summary)
                .font(Theme.body(14.5))
                .foregroundStyle(Theme.muted)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { model.startGame() } label: {
                Text("Start Game  →")
                    .lineLimit(1)
                    .fixedSize()
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!model.canStart)
            .keyboardShortcut(.return, modifiers: .command)
        }
        .frame(maxWidth: 980)
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial.opacity(0.9))
        .background(Theme.bg.opacity(0.6))
    }

    private var summary: String {
        let s = model.settings
        guard model.canStart else { return "Choose at least one category" }
        let teams = (model.currentVenue.map { " · \($0.name)" } ?? "") + (model.roster.isEmpty ? "" : " · \(model.roster.count) teams")
        if s.random { return "\(s.questionCount) questions · random mix · \(s.timerSeconds)s timer" + teams }
        let n = s.selected.count
        let diff = s.advanced ? "custom difficulty" : "difficulty \(s.difficulty)"
        return "\(s.questionCount) questions · \(n) \(n == 1 ? "category" : "categories") · \(diff) · \(s.timerSeconds)s timer" + teams
    }
}

// MARK: - Shared setup controls (also used by Edit Game)

struct CategoryGrid: View {
    let bank: QuestionBank
    let isOn: (String) -> Bool
    let toggle: (String) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 10)], spacing: 10) {
            ForEach(bank.categories) { cat in
                let on = isOn(cat.name)
                Button { toggle(cat.name) } label: {
                    HStack(spacing: 10) {
                        CategoryIcon(name: cat.name, size: 22)
                            .foregroundStyle(Theme.amber)
                        Text(cat.name)
                            .font(Theme.body(15.5, .semibold))
                            .foregroundStyle(Theme.text)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 4)
                        Checkbox(on: on)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(on ? Theme.amber.opacity(0.10) : Theme.bg2))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(on ? Theme.amber : Theme.line, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

struct Checkbox: View {
    let on: Bool
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(on ? Theme.amber : .clear)
            RoundedRectangle(cornerRadius: 6).stroke(on ? Theme.amber : Color(hex: 0x4A5089), lineWidth: 1.5)
            if on { Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(Theme.amberInk) }
        }
        .frame(width: 20, height: 20)
    }
}

struct DifficultyControl: View {
    @Binding var settings: GameSettings
    let categories: [Category]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(settings.advanced ? "—" : "\(settings.difficulty)")
                    .font(Theme.display(40))
                    .monospacedDigit()
                Text(settings.advanced ? "Set per category below" : GameSettings.describe(settings.difficulty))
                    .font(Theme.body(16))
                    .foregroundStyle(Theme.muted)
            }
            Slider(value: $settings.difficulty.asDouble, in: 1...10, step: 1)
                .tint(Theme.amber)
                .disabled(settings.advanced)
                .opacity(settings.advanced ? 0.35 : 1)
            HStack(alignment: .top) {
                endLabel("1 · Easy", "Most people in the room will know it.", .leading)
                Spacer(minLength: 20)
                endLabel("10 · Expert", "Only serious trivia buffs will get it.", .trailing)
            }
            Button {
                withAnimation(.easeOut(duration: 0.2)) { settings.advanced.toggle() }
            } label: {
                Label("Advanced: set difficulty per category", systemImage: "slider.horizontal.3")
                    .font(Theme.body(14.5, .semibold))
                    .foregroundStyle(settings.advanced ? Theme.amber : Theme.muted)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(settings.advanced ? Theme.amber : Theme.line))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)

            if settings.advanced {
                VStack(alignment: .leading, spacing: 10) {
                    Divider().overlay(Theme.line)
                    Text("Each category gets its own level. The main slider is turned off while this is open.")
                        .font(Theme.body(14)).foregroundStyle(Theme.muted)
                    if categories.isEmpty {
                        Text("Select categories above to set their difficulty.")
                            .font(Theme.body(14)).foregroundStyle(Theme.dim)
                    }
                    ForEach(categories) { cat in
                        let b = Binding<Int>(get: { settings.categoryDifficulty[cat.name] ?? settings.difficulty },
                                             set: { settings.categoryDifficulty[cat.name] = $0 })
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 16) {
                                Label { Text(cat.name) } icon: { CategoryIcon(name: cat.name, size: 18).foregroundStyle(Theme.amber) }
                                    .font(Theme.body(15, .semibold)).frame(width: 210, alignment: .leading)
                                Slider(value: b.asDouble, in: 1...10, step: 1).tint(Theme.amber)
                                Text("\(b.wrappedValue)").font(Theme.display(20)).monospacedDigit().frame(width: 32, alignment: .trailing)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Label { Text(cat.name) } icon: { CategoryIcon(name: cat.name, size: 18).foregroundStyle(Theme.amber) }
                                        .font(Theme.body(15, .semibold))
                                    Spacer()
                                    Text("\(b.wrappedValue)").font(Theme.display(20)).monospacedDigit()
                                }
                                Slider(value: b.asDouble, in: 1...10, step: 1).tint(Theme.amber)
                            }
                        }
                    }
                }
                .transition(.opacity)
            }
        }
    }

    private func endLabel(_ title: String, _ detail: String, _ align: HorizontalAlignment) -> some View {
        VStack(alignment: align, spacing: 2) {
            Text(title).font(Theme.body(13.5, .semibold)).foregroundStyle(Theme.text)
            Text(detail).font(Theme.body(13.5)).foregroundStyle(Theme.muted)
                .multilineTextAlignment(align == .leading ? .leading : .trailing)
        }
    }
}

struct TimerControl: View {
    @Binding var seconds: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(seconds)").font(Theme.display(40)).monospacedDigit()
                Text("seconds").font(Theme.body(16, .medium)).foregroundStyle(Theme.muted)
            }
            Slider(value: $seconds.asDouble, in: 10...120, step: 5)
                .tint(Theme.amber)
            HStack {
                Text("10 sec"); Spacer(); Text("120 sec")
            }
            .font(Theme.body(13.5, .semibold))
        }
    }
}

struct RandomToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(alignment: .top, spacing: 12) {
                Checkbox(on: isOn).padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Random mix").font(Theme.body(16, .semibold)).foregroundStyle(Theme.text)
                    Text("Ignore the categories and difficulty and mix questions from every category, mostly middle difficulty with some easy and some hard.")
                        .font(Theme.body(14)).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(isOn ? Theme.amber.opacity(0.10) : Theme.bg2))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(isOn ? Theme.amber : Theme.line, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The Random checkbox, just above Start Game.
struct RandomCard: View {
    let model: AppModel
    var body: some View {
        RandomToggle(isOn: Binding(get: { model.settings.random }, set: { model.setRandom($0) }))
    }
}

// MARK: - Venue and teams

struct VenuePicker: View {
    let model: AppModel
    @State private var naming = false
    @State private var renaming = false
    @State private var confirmDelete = false
    @State private var nameText = ""

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "mappin.and.ellipse")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.amber)
            Menu {
                ForEach(model.venues) { v in
                    Button {
                        model.selectVenue(v.id)
                    } label: {
                        if v.id == model.currentVenue?.id { Label(v.name, systemImage: "checkmark") } else { Text(v.name) }
                    }
                }
                Button {
                    model.selectVenue(nil)
                } label: {
                    if model.currentVenue == nil { Label("No venue", systemImage: "checkmark") } else { Text("No venue") }
                }
                Divider()
                Button { nameText = ""; naming = true } label: { Label("New venue…", systemImage: "plus") }
                if let v = model.currentVenue {
                    Button { nameText = v.name; renaming = true } label: { Label("Rename \(v.name)…", systemImage: "pencil") }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Delete \(v.name)", systemImage: "trash") }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(model.currentVenue?.name ?? "No venue picked")
                        .font(Theme.body(17, .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.bg2))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
            }
            Spacer(minLength: 0)
        }
        .alert("New venue", isPresented: $naming) {
            TextField("e.g. Brew Pub", text: $nameText)
            Button("Cancel", role: .cancel) {}
            Button("Add") { model.addVenue(nameText) }
        } message: {
            Text("Where are you running trivia?")
        }
        .alert("Rename venue", isPresented: $renaming) {
            TextField("Venue name", text: $nameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") { if let v = model.currentVenue { model.renameVenue(v.id, to: nameText) } }
        }
        .alert("Delete \(model.currentVenue?.name ?? "this venue")?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { if let v = model.currentVenue { model.deleteVenue(v.id) } }
        } message: {
            Text("Its team list goes away. The teams themselves and saved games are kept.")
        }
    }
}

struct TeamsEditor: View {
    let model: AppModel
    @State private var newName = ""
    @State private var renaming: Team?
    @State private var renameText = ""
    @FocusState private var adding: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(model.roster.enumerated()), id: \.element.id) { i, team in
                HStack(spacing: 10) {
                    Text("\(i + 1)")
                        .font(Theme.display(15))
                        .foregroundStyle(Theme.dim)
                        .frame(width: 24)
                    Button {
                        renameText = team.name
                        renaming = team
                    } label: {
                        Text(team.name)
                            .font(Theme.body(16, .semibold))
                            .foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Rename")
                    Button { model.moveRosterTeams(from: IndexSet(integer: i), to: i - 1) } label: {
                        Image(systemName: "arrow.up")
                    }
                    .buttonStyle(SmallRoundButtonStyle())
                    .disabled(i == 0)
                    .opacity(i == 0 ? 0.3 : 1)
                    .accessibilityLabel("Move \(team.name) up")
                    Button { model.removeRosterTeam(team.id) } label: { Image(systemName: "xmark") }
                        .buttonStyle(SmallRoundButtonStyle())
                        .accessibilityLabel("Take \(team.name) off tonight’s list")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.bg2))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line))
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { nameField; addButton }
                VStack(alignment: .leading, spacing: 10) { nameField; addButton }
            }
            let suggestions = model.teamSuggestions(for: newName)
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Played before")
                        .font(Theme.body(13, .semibold))
                        .foregroundStyle(Theme.dim)
                    ForEach(suggestions) { s in
                        Button {
                            model.addKnownTeamToRoster(s.team.id)
                            newName = ""
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "person.3.fill").foregroundStyle(Theme.teal)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.team.name).font(Theme.body(16, .semibold)).foregroundStyle(Theme.text)
                                    Text(s.detail).font(Theme.body(13)).foregroundStyle(Theme.muted)
                                }
                                Spacer(minLength: 8)
                                Text("Use").font(Theme.body(14, .bold)).foregroundStyle(Theme.teal)
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.teal.opacity(0.08)))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.teal.opacity(0.4)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Use \(s.team.name). \(s.detail)")
                    }
                }
            }
            HStack {
                Text(model.roster.isEmpty ? "No teams: you’ll keep score on paper." : "\(model.roster.count) \(model.roster.count == 1 ? "team" : "teams") · tap a name to rename it")
                    .font(Theme.body(14)).foregroundStyle(Theme.muted)
                Spacer()
                if !model.roster.isEmpty {
                    Button("Clear list") { model.clearRoster() }
                        .font(Theme.body(14, .medium))
                        .foregroundStyle(Theme.muted)
                        .buttonStyle(.borderless)
                }
            }
        }
        .alert("Rename team", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Team name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") { if let t = renaming { model.renameRosterTeam(t.id, to: renameText) } }
        } message: {
            Text("The new name is used at every venue.")
        }
        .onAppear { if model.demoPanel == "teams" { newName = "Harl" } }
    }

    private var nameField: some View {
        TextField("Team name, e.g. Quizzly Bears", text: $newName)
            .textFieldStyle(.plain)
            .font(Theme.body(16))
            .autocorrectionDisabled()
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.bg2))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
            .focused($adding)
            .submitLabel(.done)
            .onSubmit(add)
    }

    private var addButton: some View {
        Button("Add team", action: add)
            .buttonStyle(GhostButtonStyle(size: 15))
            .fixedSize()
            .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    private func add() {
        model.addRosterTeam(newName)
        newName = ""
        adding = true
    }
}

struct RoundLengthPicker: View {
    @Binding var roundLength: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Scorecard every")
                .font(Theme.body(15, .semibold))
                .foregroundStyle(Theme.text)
            Picker("Scorecard every", selection: $roundLength) {
                ForEach(GameSettings.roundChoices, id: \.self) { n in
                    Text(n == 0 ? "End of game" : "\(n) questions").tag(n)
                }
            }
            .pickerStyle(.segmented)
        }
    }
}

struct ShowAnswersToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Show Answer button on each question")
                    .font(Theme.body(16, .semibold))
                    .foregroundStyle(Theme.text)
                Text(isOn ? "You can reveal each answer as you go."
                          : "Answers stay hidden until the scorecard at the end of the round.")
                    .font(Theme.body(14))
                    .foregroundStyle(Theme.muted)
            }
        }
        .tint(Theme.teal)
    }
}

/// Says whether the TV has its own screen yet, and how to get it.
struct HostModeCard: View {
    let model: AppModel
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: model.externalDisplayConnected ? "tv.badge.wifi" : "tv")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(model.hostScreenActive ? Theme.teal : Theme.muted)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(Theme.body(16, .semibold))
                        .foregroundStyle(Theme.text)
                    Text(detail)
                        .font(Theme.body(14))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if !model.externalDisplayConnected {
                Button(expanded ? "Hide steps" : "How to connect the TV") { withAnimation { expanded.toggle() } }
                    .font(Theme.body(14, .semibold))
                    .foregroundStyle(Theme.amber)
                    .buttonStyle(.borderless)
                if expanded {
                    VStack(alignment: .leading, spacing: 6) {
                        step(1, "Open Control Center (swipe down from the top-right corner).")
                        step(2, "Tap Screen Mirroring and pick your Apple TV or AirPlay TV. Or plug in a USB-C or Lightning to HDMI adapter.")
                        step(3, "Come back here. The TV switches to its own screen and this one becomes your host screen.")
                    }
                    .transition(.opacity)
                }
            }
            Toggle(isOn: Binding(get: { model.preferMirror }, set: { model.preferMirror = $0 })) {
                Text("Show this whole screen on the TV instead")
                    .font(Theme.body(14))
                    .foregroundStyle(Theme.muted)
            }
            .tint(Theme.teal)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(model.hostScreenActive ? Theme.teal.opacity(0.08) : Theme.bg2))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(model.hostScreenActive ? Theme.teal.opacity(0.5) : Theme.line))
    }

    private var title: String {
        if model.hostScreenActive { return "Host mode is on" }
        if model.externalDisplayConnected { return "TV connected, showing this screen" }
        return "No TV connected yet"
    }

    private var detail: String {
        if model.hostScreenActive { return "The TV shows the room’s view. This screen is yours: answers, scoring and controls stay private." }
        if model.externalDisplayConnected { return "The room sees everything here, buttons included. Turn off the switch below for a private host screen." }
        return "Connect the TV with AirPlay or HDMI and the app gives the TV its own picture, while this screen becomes a private host screen."
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n).").font(Theme.body(14, .bold)).foregroundStyle(Theme.amber)
            Text(text).font(Theme.body(14)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct StepCard<Content: View>: View {
    let number: Int
    let title: String
    let hint: String
    var trailing: AnyView? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Text("\(number)")
                    .font(Theme.display(17))
                    .foregroundStyle(Theme.amberInk)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Theme.amber))
                Text(title)
                    .font(Theme.display(24, .bold))
                    .foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                if let trailing { trailing }
            }
            Text(hint)
                .font(Theme.body(15))
                .foregroundStyle(Theme.muted)
                .padding(.top, 6)
                .padding(.bottom, 18)
            content
        }
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(LinearGradient(colors: [Color.white.opacity(0.035), Color.white.opacity(0.01)], startPoint: .top, endPoint: .bottom))
        )
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.line))
    }
}
