import DictationBridge
import SwiftUI

/// One verdict about whether dictation will work right now, and the one thing to do about it.
struct Readiness: Equatable {
    enum Mark: Equatable {
        case off, paused, loading, live, recording, transcribing, caution
    }

    enum Action: Equatable {
        case turnOn, turnOff, setUp, openSettings
        /// The mic is turning on; the button shows a spinner.
        case busy
    }

    var title: String
    var detail: String
    var mark: Mark
    var action: Action

    static func resolve(
        phase: DictationPhase,
        isArming: Bool,
        checklist: SetupChecklist,
        microphoneDenied: Bool,
        hostMessage: String?,
        errorMessage: String?
    ) -> Readiness {
        if !checklist.isDone(.model) {
            return Readiness(title: "Finish setup", detail: "Model missing", mark: .caution, action: .setUp)
        }
        if !checklist.isDone(.microphone) {
            return microphoneDenied
                ? Readiness(title: "Finish setup", detail: "Mic access off", mark: .caution, action: .openSettings)
                : Readiness(title: "Finish setup", detail: "Mic not allowed", mark: .caution, action: .setUp)
        }
        if !checklist.isDone(.keyboard) {
            return Readiness(title: "Finish setup", detail: "No keyboard", mark: .caution, action: .openSettings)
        }
        if isArming {
            return Readiness(title: "Mic on", detail: "Model loading", mark: .loading, action: .busy)
        }
        switch phase {
        case .idle:
            if let errorMessage {
                return Readiness(title: "Mic off", detail: errorMessage, mark: .caution, action: .turnOn)
            }
            return Readiness(title: "Ready to dictate", detail: hostMessage ?? "Mic off", mark: .off, action: .turnOn)
        case .paused:
            return Readiness(title: "Mic paused", detail: hostMessage ?? "Comes back by itself", mark: .paused, action: .turnOn)
        case .loading:
            return Readiness(title: "Mic on", detail: "Model loading", mark: .loading, action: .turnOff)
        case .armed:
            return Readiness(title: "Ready to dictate", detail: "Mic on", mark: .live, action: .turnOff)
        case .capturing:
            return Readiness(title: "Ready to dictate", detail: "Recording", mark: .recording, action: .turnOff)
        case .transcribing:
            return Readiness(title: "Ready to dictate", detail: "Transcribing", mark: .transcribing, action: .turnOff)
        }
    }
}

/// The graphite card at the top of the app: a still logo line, the verdict, and one action.
/// Graphite in both appearances, so its colors are the dark-appearance ones.
struct ReadinessCard: View {
    let readiness: Readiness
    let perform: (Readiness.Action) -> Void

    private static let readyGreen = Color(hex: 0x4CC28A)
    private static let cautionAmber = Color(hex: 0xEEA63E)

    var body: some View {
        HStack(spacing: 12) {
            WaveLine(cycles: 5, lineWidth: 1.8)
                .stroke(Palette.coral, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                .frame(width: 34, height: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(readiness.title)
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .foregroundStyle(Palette.onGraphite)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    mark
                    Text(readiness.detail)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(readiness.mark == .caution ? Self.cautionAmber : Palette.onGraphite2)
            }
            .accessibilityElement(children: .combine)
            .layoutPriority(1)
            Spacer(minLength: 8)
            button
        }
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .padding(.vertical, 16)
        .background(Palette.graphite, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
        }
    }

    @ViewBuilder
    private var mark: some View {
        switch readiness.mark {
        case .off:
            Circle().strokeBorder(Palette.onGraphite2, lineWidth: 1.5).frame(width: 8, height: 8)
        case .paused:
            Image(systemName: "pause.circle").font(.system(size: 10, weight: .semibold))
        case .loading:
            Image(systemName: "circle.lefthalf.filled").font(.system(size: 9)).foregroundStyle(Self.readyGreen)
        case .live:
            Circle().fill(Self.readyGreen).frame(width: 8, height: 8)
        case .recording:
            RoundedRectangle(cornerRadius: 2).fill(Palette.coral).frame(width: 8, height: 8)
        case .transcribing:
            ProgressView().controlSize(.mini).tint(Palette.onGraphite2)
        case .caution:
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11))
        }
    }

    @ViewBuilder
    private var button: some View {
        switch readiness.action {
        case .busy:
            ProgressView()
                .tint(Palette.onGraphite)
                .frame(width: 44, height: 36)
        case .turnOff:
            Button("Turn off") { perform(.turnOff) }
                .buttonStyle(CardButtonStyle(prominent: false))
        case .turnOn:
            Button("Turn on") { perform(.turnOn) }
                .buttonStyle(CardButtonStyle(prominent: true))
        case .setUp:
            Button("Set up") { perform(.setUp) }
                .buttonStyle(CardButtonStyle(prominent: true))
        case .openSettings:
            Button("Open Settings") { perform(.openSettings) }
                .buttonStyle(CardButtonStyle(prominent: true))
        }
    }
}

/// Coral for the one primary action, a quiet tint for turning the mic off.
private struct CardButtonStyle: ButtonStyle {
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(prominent ? Palette.onCoral : Palette.onGraphite)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(prominent ? AnyShapeStyle(Palette.coral) : AnyShapeStyle(.white.opacity(0.14)), in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
