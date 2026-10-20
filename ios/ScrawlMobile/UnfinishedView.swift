import DictationBridge
import SwiftUI

/// Recordings that never became text. Each one can be retried or deleted.
struct UnfinishedView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            Section {
                ForEach(model.unfinished) { clip in
                    row(for: clip)
                }
            } footer: {
                if !model.unfinished.isEmpty {
                    Text("Kept until it becomes text, you delete it, or 7 days pass. Scrawl also retries these when the mic turns on.")
                }
            }
            .warmRows()
        }
        .warmGroupedBackground()
        .overlay {
            if model.unfinished.isEmpty {
                ContentUnavailableView(
                    "Nothing Unfinished",
                    systemImage: "checkmark.circle",
                    description: Text("If a recording can't become text, Scrawl keeps the audio here so you can try again.")
                )
            }
        }
        .navigationTitle("Didn't Finish")
    }

    private func row(for clip: PendingClip) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title(for: clip))
                    .foregroundStyle(Palette.ink)
                if let error = clip.lastError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(Palette.ink2)
                }
            }
            Spacer()
            if model.retrying.contains(clip.id) {
                ProgressView()
            } else {
                Button("Retry") {
                    model.retry(clip)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Palette.coralText)
            }
        }
        .swipeActions {
            Button("Delete", role: .destructive) {
                model.discard(clip)
            }
        }
    }

    private func title(for clip: PendingClip) -> String {
        let when = clip.createdAt.formatted(.relative(presentation: .named))
        if let duration = clip.duration {
            return "\(Int(duration)) s recording, \(when)"
        }
        return "Recording, \(when)"
    }
}
