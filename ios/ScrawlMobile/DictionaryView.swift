import DictionaryStore
import SwiftUI

struct DictionaryView: View {
    let store: DictionaryStoring

    @State private var terms: [VocabularyTerm] = []
    @State private var newTerm = ""
    @State private var editingTerm: VocabularyTerm?
    @State private var editedValue = ""
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("Add a word or phrase", text: $newTerm)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("Add", action: addTerm)
                        .disabled(newTerm.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } footer: {
                Text("Words added here are recognized exactly as spelled, like product or project names the model wouldn't otherwise get right.")
            }
            Section {
                ForEach(terms, id: \.value) { term in
                    Text(term.value)
                        .onTapGesture { beginEditing(term) }
                }
                .onDelete(perform: deleteTerms)
            }
        }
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
