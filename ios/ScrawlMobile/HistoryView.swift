import SwiftUI
import TranscriptHistoryStore
import UIKit

struct HistoryView: View {
    @EnvironmentObject private var model: AppModel
    @State private var query = ""
    @State private var copiedID: UUID?
    @State private var confirmingClear = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                ForEach(records) { record in
                    HistoryRow(record: record, copied: copiedID == record.id)
                        .contentShape(Rectangle())
                        .onTapGesture { copy(record) }
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                delete([record.id])
                            }
                        }
                        .contextMenu {
                            Button("Copy", systemImage: "doc.on.doc") { copy(record) }
                            Button("Delete", systemImage: "trash", role: .destructive) { delete([record.id]) }
                        }
                }
            } footer: {
                if !model.history.isEmpty {
                    Text(footerText)
                }
            }
            .warmRows()
        }
        .warmGroupedBackground()
        .overlay {
            if model.history.isEmpty {
                ContentUnavailableView(
                    "No Dictations",
                    systemImage: "waveform",
                    description: Text("What you dictate with the Scrawl keyboard shows up here.")
                )
            } else if records.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .searchable(text: $query)
        .navigationTitle("History")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Clear All", role: .destructive) { confirmingClear = true }
                    .disabled(model.history.isEmpty)
            }
        }
        .confirmationDialog("Delete all dictations?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Delete All", role: .destructive, action: clearAll)
        } message: {
            Text("This can't be undone.")
        }
        .alert("Couldn't update history", isPresented: errorBinding) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var footerText: String {
        let kept = "Scrawl keeps your last 100 dictations on this iPhone. Tap one to copy it."
        guard model.lifetimeWords > 0 else { return kept }
        return "\(model.lifetimeWords.formatted(.number.grouping(.automatic))) words dictated so far. " + kept
    }

    private var records: [TranscriptRecord] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return model.history }
        return model.history.filter { $0.text.localizedCaseInsensitiveContains(trimmed) }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private func copy(_ record: TranscriptRecord) {
        UIPasteboard.general.string = record.text
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        copiedID = record.id
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if copiedID == record.id { copiedID = nil }
        }
    }

    private func delete(_ ids: Set<UUID>) {
        do {
            try model.deleteHistory(ids: ids)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func clearAll() {
        do {
            try model.clearHistory()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct HistoryRow: View {
    let record: TranscriptRecord
    let copied: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(record.text)
                .foregroundStyle(Palette.ink)
                .lineLimit(4)
            HStack(spacing: 4) {
                Text(details)
                Spacer(minLength: 8)
                if copied {
                    Label("Copied", systemImage: "checkmark")
                        .foregroundStyle(Palette.ready)
                        .transition(.opacity)
                }
            }
            .font(.caption)
            .foregroundStyle(Palette.ink2)
            .animation(.default, value: copied)
        }
    }

    /// "2 min. ago · Messages · 12s", leaving out whatever isn't known.
    private var details: String {
        var parts = [record.createdAt.formatted(.relative(presentation: .named))]
        if let app = AppNames.name(for: record.appBundleID) {
            parts.append(app)
        }
        if let milliseconds = record.recordingDurationMS {
            parts.append(Duration.milliseconds(milliseconds).formatted(.units(allowed: [.minutes, .seconds], width: .narrow)))
        }
        return parts.joined(separator: " · ")
    }
}
