import SwiftUI
import UniformTypeIdentifiers

/// The host's own questions: import a spreadsheet, get the template, add or fix one at a time.
struct YourQuestionsView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var preview: ImportPreview?
    @State private var importError: String?
    @State private var editing: CustomQuestion?
    @State private var adding = false
    @State private var templateURL: URL?

    private var grouped: [(String, [CustomQuestion])] {
        Dictionary(grouping: model.customQuestions, by: \.category)
            .map { ($0.key, $0.value.sorted { ($0.difficulty, $0.text) < ($1.difficulty, $1.text) }) }
            .sorted { $0.0 < $1.0 }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Add your own questions, like local history or a round about your venue. They play like the built-in ones: no repeats, and points equal difficulty.")
                            .font(Theme.body(15))
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Button { importing = true } label: {
                            Label("Import a spreadsheet (CSV)", systemImage: "square.and.arrow.down")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PrimaryButtonStyle(size: 17))
                        HStack(spacing: 10) {
                            Button { adding = true } label: {
                                Label("Add one", systemImage: "plus").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(GhostButtonStyle(size: 15))
                            if let templateURL {
                                ShareLink(item: templateURL) {
                                    Label("Get the template", systemImage: "doc.badge.arrow.up").frame(maxWidth: .infinity)
                                }
                                .buttonStyle(GhostButtonStyle(size: 15))
                            }
                        }
                        Text("Spreadsheet columns: category, difficulty (1 to 10), question, answer. Save it as CSV from Excel, Numbers or Google Sheets.")
                            .font(Theme.body(13))
                            .foregroundStyle(Theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 6)
                }
                .listRowBackground(Theme.bg2)

                if model.customQuestions.isEmpty {
                    Section {
                        Text("No questions of your own yet.")
                            .foregroundStyle(Theme.muted)
                    }
                    .listRowBackground(Theme.bg2)
                }
                ForEach(grouped, id: \.0) { category, items in
                    Section {
                        ForEach(items) { q in
                            Button { editing = q } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    Text("\(q.difficulty)")
                                        .font(Theme.display(14, .heavy))
                                        .foregroundStyle(Theme.amberInk)
                                        .frame(width: 26, height: 26)
                                        .background(Circle().fill(Theme.amber))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(q.text).font(Theme.body(15)).foregroundStyle(Theme.text)
                                        Text(q.answer).font(Theme.body(14, .semibold)).foregroundStyle(Theme.teal)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button(role: .destructive) { model.deleteCustomQuestions([q.id]) } label: { Label("Delete", systemImage: "trash") }
                            }
                        }
                    } header: {
                        Text("\(category) · \(items.count)")
                    }
                    .listRowBackground(Theme.bg2)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle("Your questions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText, .text],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else { importError = "That file couldn’t be opened."; return }
                let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
                preview = model.previewImport(text)
            case .failure:
                importError = "That file couldn’t be opened."
            }
        }
        .sheet(item: Binding(get: { preview.map(PreviewBox.init) }, set: { if $0 == nil { preview = nil } })) { box in
            ImportPreviewView(preview: box.preview) {
                model.commitImport(box.preview)
                preview = nil
            } cancel: {
                preview = nil
            }
        }
        .sheet(item: $editing) { q in
            QuestionFormView(model: model, original: q)
        }
        .sheet(isPresented: $adding) {
            QuestionFormView(model: model, original: nil)
        }
        .alert("Import failed", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
        .onAppear(perform: writeTemplate)
    }

    private func writeTemplate() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Trivia Night questions template.csv")
        if (try? QuestionImporter.template.write(to: url, atomically: true, encoding: .utf8)) != nil {
            templateURL = url
        }
    }
}

private struct PreviewBox: Identifiable {
    let preview: ImportPreview
    var id: Int { preview.questions.count &* 31 &+ preview.skipped.count &* 7 &+ preview.duplicates }
}

/// "42 questions ready, 2 skipped" before anything is saved.
struct ImportPreviewView: View {
    let preview: ImportPreview
    let confirm: () -> Void
    let cancel: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("\(preview.questions.count) \(preview.questions.count == 1 ? "question" : "questions") ready to add",
                          systemImage: preview.questions.isEmpty ? "exclamationmark.circle" : "checkmark.circle.fill")
                        .foregroundStyle(preview.questions.isEmpty ? Theme.amber : Theme.teal)
                    if preview.duplicates > 0 {
                        Label("\(preview.duplicates) already in the app, skipped", systemImage: "equal.circle")
                            .foregroundStyle(Theme.muted)
                    }
                    if !preview.categories.isEmpty {
                        Text("Categories: " + preview.categories.joined(separator: ", "))
                            .foregroundStyle(Theme.muted)
                    }
                }
                .listRowBackground(Theme.bg2)
                if !preview.skipped.isEmpty {
                    Section("Skipped lines") {
                        ForEach(Array(preview.skipped.prefix(50).enumerated()), id: \.offset) { _, line in
                            Text(line).font(Theme.body(14)).foregroundStyle(Theme.muted)
                        }
                        if preview.skipped.count > 50 {
                            Text("…and \(preview.skipped.count - 50) more").foregroundStyle(Theme.dim)
                        }
                    }
                    .listRowBackground(Theme.bg2)
                }
                if !preview.questions.isEmpty {
                    Section("First few") {
                        ForEach(preview.questions.prefix(5)) { q in
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(q.category) · \(q.difficulty) pts").font(Theme.body(12, .semibold)).foregroundStyle(Theme.amber)
                                Text(q.text).foregroundStyle(Theme.text)
                                Text(q.answer).foregroundStyle(Theme.teal)
                            }
                        }
                    }
                    .listRowBackground(Theme.bg2)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle("Import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add \(preview.questions.count)", action: confirm).disabled(preview.questions.isEmpty)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// Add or fix one question.
struct QuestionFormView: View {
    let model: AppModel
    let original: CustomQuestion?
    @Environment(\.dismiss) private var dismiss
    @State private var category = CustomQuestion.defaultCategory
    @State private var newCategory = ""
    @State private var difficulty = 5
    @State private var text = ""
    @State private var answer = ""
    @State private var loaded = false

    private let newTag = "__new__"

    var body: some View {
        NavigationStack {
            Form {
                Section("Question") {
                    TextField("Question", text: $text, axis: .vertical).lineLimit(2...5)
                    TextField("Answer", text: $answer)
                }
                Section("Category") {
                    Picker("Category", selection: $category) {
                        ForEach(model.customCategoryNames, id: \.self) { Text($0).tag($0) }
                        ForEach(model.builtIn.categories.map(\.name).filter { !model.customCategoryNames.contains($0) }, id: \.self) { Text($0).tag($0) }
                        Text("New category…").tag(newTag)
                    }
                    if category == newTag {
                        TextField("Category name, e.g. Salem History", text: $newCategory)
                    }
                }
                Section {
                    Stepper(value: $difficulty, in: 1...10) {
                        HStack {
                            Text("Difficulty")
                            Spacer()
                            Text("\(difficulty) · \(difficulty) pts").foregroundStyle(Theme.muted)
                        }
                    }
                } footer: {
                    Text(GameSettings.describe(difficulty))
                }
                if let original {
                    Section {
                        Button("Delete this question", role: .destructive) {
                            model.deleteCustomQuestions([original.id])
                            dismiss()
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle(original == nil ? "Add a question" : "Edit question")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let cat = category == newTag ? newCategory : category
                        let q = CustomQuestion(category: cat, difficulty: difficulty, text: text, answer: answer)
                        model.saveCustomQuestion(q, replacing: original?.id)
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty
                              || answer.trimmingCharacters(in: .whitespaces).isEmpty
                              || (category == newTag && newCategory.trimmingCharacters(in: .whitespaces).isEmpty))
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let o = original {
                category = o.category
                difficulty = o.difficulty
                text = o.text
                answer = o.answer
            }
        }
    }
}
