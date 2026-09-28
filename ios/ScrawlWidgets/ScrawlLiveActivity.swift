import ActivityKit
import AppIntents
import DictationBridge
import SwiftUI
import WidgetKit

struct ScrawlLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ScrawlActivityAttributes.self) { context in
            LockScreenBanner(snapshot: context.state, isStale: context.isStale)
                .padding(16)
        } dynamicIsland: { context in
            let snapshot = context.state
            let isStale = context.isStale
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    PhaseTitle(snapshot: snapshot, isStale: isStale)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !isStale {
                        PhaseClock(snapshot: snapshot)
                            .font(.title3.weight(.semibold))
                            .frame(maxWidth: 72, alignment: .trailing)
                            .padding(.trailing, 4)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ExpandedDetail(snapshot: snapshot, isStale: isStale)
                }
            } compactLeading: {
                PhaseGlyph(phase: snapshot.phase, isStale: isStale)
            } compactTrailing: {
                if !isStale {
                    PhaseClock(snapshot: snapshot)
                        .frame(maxWidth: 44)
                }
            } minimal: {
                PhaseGlyph(phase: snapshot.phase, isStale: isStale)
            }
            .keylineTint(isStale ? .secondary : PhaseStyle.tint(snapshot.phase))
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

    /// Shown when the app never updated the activity past its stale date: iOS killed Scrawl.
    static let staleTitle = "Scrawl stopped"
}

private struct PhaseGlyph: View {
    let phase: DictationPhase
    let isStale: Bool

    var body: some View {
        Image(systemName: isStale ? "mic.slash.fill" : PhaseStyle.symbol(phase))
            .foregroundStyle(isStale ? Color.secondary : PhaseStyle.tint(phase))
    }
}

/// Countdown to idle while armed, elapsed time while recording. The system ticks both, so
/// the app never pushes a per-second update. Hidden entirely when the timers setting is off.
private struct PhaseClock: View {
    let snapshot: ActivitySnapshot

    var body: some View {
        if LiveActivitySettings.showsCountdown {
            clock
        }
    }

    @ViewBuilder
    private var clock: some View {
        switch snapshot.phase {
        case .armed:
            if let deadline = snapshot.idleDeadline {
                Text(timerInterval: min(Date.now, deadline)...deadline, countsDown: true, showsHours: false)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
            }
        case .capturing:
            if let start = snapshot.captureStartedAt {
                Text(
                    timerInterval: start...start.addingTimeInterval(ArmedSessionPolicy().maxCaptureDuration),
                    countsDown: false,
                    showsHours: false
                )
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.red)
            }
        case .idle, .loading, .transcribing:
            EmptyView()
        }
    }
}

private struct PhaseTitle: View {
    let snapshot: ActivitySnapshot
    let isStale: Bool

    var body: some View {
        Label {
            Text(isStale ? PhaseStyle.staleTitle : PhaseStyle.title(snapshot.phase))
                .font(.headline)
        } icon: {
            PhaseGlyph(phase: snapshot.phase, isStale: isStale)
        }
    }
}

/// The expanded island's bottom row: the latest dictation (redacted when the phone is
/// locked) or a hint, and the Turn Off button.
private struct ExpandedDetail: View {
    let snapshot: ActivitySnapshot
    let isStale: Bool

    var body: some View {
        HStack(spacing: 12) {
            if !isStale, LiveActivitySettings.showsSnippet, let text = snapshot.lastText {
                Text(text)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .privacySensitive()
            } else {
                Text(StatusLine.hint(for: snapshot.phase, isStale: isStale))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            if !isStale {
                TurnOffButton()
            }
        }
        .padding(.horizontal, 4)
    }
}

/// Lock Screen and notification banner. Never shows dictated text.
private struct LockScreenBanner: View {
    let snapshot: ActivitySnapshot
    let isStale: Bool

    var body: some View {
        HStack(spacing: 12) {
            PhaseGlyph(phase: snapshot.phase, isStale: isStale)
                .font(.title2)
                .frame(width: 44, height: 44)
                .background(.fill.tertiary, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(isStale ? PhaseStyle.staleTitle : PhaseStyle.title(snapshot.phase))
                    .font(.headline)
                subtitle
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if !isStale {
                TurnOffButton()
            }
        }
    }

    @ViewBuilder
    private var subtitle: some View {
        if !isStale, LiveActivitySettings.showsCountdown, snapshot.phase == .armed, let deadline = snapshot.idleDeadline {
            Text("Turns off in \(Text(timerInterval: min(Date.now, deadline)...deadline, countsDown: true, showsHours: false))")
                .monospacedDigit()
        } else {
            Text(StatusLine.hint(for: snapshot.phase, isStale: isStale))
        }
    }
}

private enum StatusLine {
    static func hint(for phase: DictationPhase, isStale: Bool) -> String {
        if isStale { return "Open Scrawl to turn the mic back on." }
        switch phase {
        case .loading: return "Recording starts when the model is ready."
        case .armed: return "Tap the mic on the Scrawl keyboard to dictate."
        case .capturing: return "Tap the mic again to stop."
        case .transcribing: return "Your words are on the way."
        case .idle: return "The mic is off."
        }
    }
}

private struct TurnOffButton: View {
    var body: some View {
        Button(intent: DisarmMicIntent()) {
            Label("Turn off", systemImage: "mic.slash.fill")
                .font(.footnote.weight(.semibold))
        }
        .buttonStyle(.bordered)
        .tint(.red)
        .accessibilityLabel("Turn off the Scrawl mic")
    }
}
