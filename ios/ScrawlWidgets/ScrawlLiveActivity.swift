import ActivityKit
import DictationBridge
import SwiftUI
import WidgetKit

struct ScrawlLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ScrawlActivityAttributes.self) { context in
            Label(PhaseStyle.title(context.state.phase), systemImage: PhaseStyle.symbol(context.state.phase))
                .padding(16)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(PhaseStyle.title(context.state.phase), systemImage: PhaseStyle.symbol(context.state.phase))
                }
            } compactLeading: {
                Image(systemName: PhaseStyle.symbol(context.state.phase))
                    .foregroundStyle(PhaseStyle.tint(context.state.phase))
            } compactTrailing: {
                EmptyView()
            } minimal: {
                Image(systemName: PhaseStyle.symbol(context.state.phase))
                    .foregroundStyle(PhaseStyle.tint(context.state.phase))
            }
        }
    }
}

enum PhaseStyle {
    static func title(_ phase: DictationPhase) -> String {
        switch phase {
        case .idle: "Mic off"
        case .loading: "Loading model"
        case .armed: "Mic on"
        case .capturing: "Listening"
        case .transcribing: "Transcribing"
        }
    }

    static func symbol(_ phase: DictationPhase) -> String {
        switch phase {
        case .idle: "mic.slash.fill"
        case .loading: "hourglass"
        case .armed: "mic.fill"
        case .capturing: "waveform"
        case .transcribing: "text.bubble.fill"
        }
    }

    static func tint(_ phase: DictationPhase) -> Color {
        switch phase {
        case .idle: .secondary
        case .loading: .yellow
        case .armed: .green
        case .capturing: .red
        case .transcribing: .blue
        }
    }
}
