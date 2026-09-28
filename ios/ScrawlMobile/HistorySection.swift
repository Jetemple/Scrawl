import SwiftUI
import UIKit

struct HistorySection: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Section("Recent") {
            if model.history.isEmpty {
                Text("Nothing dictated yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(model.history.prefix(5)) { record in
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.text)
                    Text(record.createdAt.formatted(.relative(presentation: .named)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .contextMenu {
                    Button("Copy", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = record.text
                    }
                }
            }
            if !model.history.isEmpty {
                NavigationLink {
                    HistoryView()
                } label: {
                    LabeledContent("All dictations", value: "\(model.history.count)")
                }
            }
        }
    }
}
