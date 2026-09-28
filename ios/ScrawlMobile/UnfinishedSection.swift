import DictationBridge
import SwiftUI

struct UnfinishedSection: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if !model.unfinished.isEmpty {
            Section {
                ForEach(model.unfinished) { clip in
                    row(for: clip)
                }
            } header: {
                Text("Didn't finish")
            } footer: {
                Text("Kept until it becomes text, you delete it, or 7 days pass.")
            }
        }
    }

    @ViewBuilder
    private func row(for clip: PendingClip) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(for: clip))
                    if let error = clip.lastError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.secondary)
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
                }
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
