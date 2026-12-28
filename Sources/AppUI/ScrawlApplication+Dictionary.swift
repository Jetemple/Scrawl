import AppKit

extension StatusBarAppDelegate {
    func saveDictionaryEntry(
        originalWrong: String?,
        wrong: String,
        correct: String,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        let store = runtime.dictionaryStore
        dictionaryActionQueue.async { [weak self] in
            let result = Result {
                if let originalWrong {
                    try store.replace(originalWrong: originalWrong, wrong: wrong, correct: correct)
                } else {
                    try store.addOrReplace(wrong: wrong, correct: correct)
                }
            }
            DispatchQueue.main.async {
                if case .success = result {
                    self?.refreshPreferencesWindow()
                }
                completion(result)
            }
        }
    }

    func deleteDictionaryEntries(
        wrongValues: Set<String>,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        let store = runtime.dictionaryStore
        dictionaryActionQueue.async { [weak self] in
            let result = Result { try store.delete(wrongValues: wrongValues) }
            DispatchQueue.main.async {
                if case .success = result {
                    self?.refreshPreferencesWindow()
                }
                completion(result)
            }
        }
    }
}
