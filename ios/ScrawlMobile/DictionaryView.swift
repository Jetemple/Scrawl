import DictionaryStore
import SwiftUI

struct DictionaryView: View {
    let store: DictionaryStoring

    @State private var terms: [VocabularyTerm] = []
    @State private var newTerm = ""
    @State private var editingTerm: VocabularyTerm?
    @State private var editedValue = ""
    @State private var errorMessage: String?
    @State private var corrections: [DictionaryEntry] = []
    @State private var heardText = ""
    @State private var correctText = ""

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("Add a word or phrase", text: $newTerm)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("Add", action: addTerm)
                        .tint(Palette.coralText)
                        .disabled(newTerm.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } footer: {
                Text("Words added here are recognized exactly as spelled, like product or project names the model wouldn't otherwise get right.")
            }
            .warmRows()
            Section {
                ForEach(terms, id: \.value) { term in
                    Text(term.value)
                        .onTapGesture { beginEditing(term) }
                }
                .onDelete(perform: deleteTerms)
            } header: {
                Text("Words")
            }
            .warmRows()
            Section {
                HStack {
                    TextField("Heard", text: $heardText)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Text("→")
                        .foregroundStyle(Palette.ink2)
                    TextField("Replace with", text: $correctText)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("Add", action: addCorrection)
                        .tint(Palette.coralText)
                        .disabled(addCorrectionDisabled)
                }
            } header: {
                Text("Corrections")
            } footer: {
                Text("When the model hears one thing but you said another, add the pair here. For example, Heard \"Andrew\" Replace with \"Anduril\".")
            }
            .warmRows()
            Section {
                ForEach(corrections, id: \.wrong) { entry in
                    HStack {
                        Text(entry.wrong)
                        Text("→")
                            .foregroundStyle(Palette.ink2)
                        Text(entry.correct)
                    }
                }
                .onDelete(perform: deleteCorrections)
            }
            .warmRows()
        }
        .warmGroupedBackground()
        .navigationTitle("Dictionary")
        .alert("Rename term", isPresented: editingBinding) {
            TextField("Word or phrase", text: $editedValue)
            Button("Save", action: saveEdit)
            Button("Cancel", role: .cancel) { editingTerm = nil }
        }
        .alert("Couldn't update dictionary", isPresented: errorBinding) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .onAppear(perform: reload)
    }

    private var editingBinding: Binding<Bool> {
        Binding(get: { editingTerm != nil }, set: { if !$0 { editingTerm = nil } })
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private func reload() {
        terms = store.terms()
        corrections = store.entries().filter { $0.wrong != $0.correct }
    }

    private var addCorrectionDisabled: Bool {
        heardText.trimmingCharacters(in: .whitespaces).isEmpty
            || correctText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func addCorrection() {
        let heard = heardText.trimmingCharacters(in: .whitespaces)
        let correct = correctText.trimmingCharacters(in: .whitespaces)
        guard !heard.isEmpty, !correct.isEmpty else { return }
        do {
            try store.addOrReplace(wrong: heard, correct: correct)
            heardText = ""
            correctText = ""
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteCorrections(at offsets: IndexSet) {
        let values = Set(offsets.map { corrections[$0].wrong })
        do {
            try store.delete(wrongValues: values)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func addTerm() {
        let trimmed = newTerm.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        do {
            try store.addTerm(trimmed)
            newTerm = ""
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func beginEditing(_ term: VocabularyTerm) {
        editingTerm = term
        editedValue = term.value
    }

    private func saveEdit() {
        guard let editingTerm else { return }
        let trimmed = editedValue.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { self.editingTerm = nil; return }
        do {
            try store.replaceTerm(original: editingTerm.value, with: trimmed)
            self.editingTerm = nil
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteTerms(at offsets: IndexSet) {
        let values = Set(offsets.map { terms[$0].value })
        do {
            try store.deleteTerms(values)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
