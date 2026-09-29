import SwiftUI
import WritingStyle

/// Every app with its own style, plus every app Jack has dictated into, each with a picker.
struct AppStylesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var overrides: [String: WritingStyle] = [:]

    var body: some View {
        Form {
            Section {
                if bundleIDs.isEmpty {
                    Text("Dictate into an app with the Scrawl keyboard and it shows up here.")
                        .foregroundStyle(.secondary)
                }
                ForEach(bundleIDs, id: \.self) { bundleID in
                    VStack(alignment: .leading, spacing: 2) {
                        Picker(AppNames.displayName(for: bundleID), selection: binding(for: bundleID)) {
                            Text("Default (\(model.writingStyle.displayName))").tag(WritingStyle?.none)
                            ForEach(WritingStyle.allCases, id: \.self) { style in
                                Text(style.displayName).tag(style)
                            }
                        }
                        Text(WritingStyleFormatter.apply(style: overrides[bundleID] ?? model.writingStyle, to: WritingStyle.previewSource))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("You can also tap the style next to the mic on the Scrawl keyboard to change it for the app you're in.")
            }
        }
        .navigationTitle("Per-App Styles")
        .onAppear { overrides = model.appStyles.overrides() }
    }

    private var bundleIDs: [String] {
        let dictated = model.history.compactMap(\.appBundleID)
        return Set(overrides.keys).union(dictated).sorted {
            AppNames.displayName(for: $0).localizedCaseInsensitiveCompare(AppNames.displayName(for: $1)) == .orderedAscending
        }
    }

    private func binding(for bundleID: String) -> Binding<WritingStyle?> {
        Binding {
            overrides[bundleID]
        } set: { style in
            model.appStyles.setStyle(style, for: bundleID)
            overrides = model.appStyles.overrides()
        }
    }
}
