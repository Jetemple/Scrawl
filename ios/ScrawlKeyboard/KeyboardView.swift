import DictationBridge
import SwiftUI
import UIKit
import WritingStyle

/// The voice layout: a status line with one contextual chip, the voice control, and a bottom row.
/// Sizes are fixed, not Dynamic Type, because the keyboard is a fixed 260pt tall.
struct KeyboardView: View {
    @ObservedObject var model: KeyboardModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                StatusChip(status: status)
                Spacer(minLength: 0)
                contextualChip
            }
            .frame(height: 30)
            .padding(.horizontal, 2)
            VoiceControl(
                mode: model.mode,
                onPress: model.pressMic,
                onRelease: { model.releaseMic(openURL: openURL) },
                onAbandon: model.abandonMic
            )
            HStack(spacing: 6) {
                if model.showsGlobe {
                    GlobeKey(controller: model.controller)
                        .frame(width: 64)
                        .background(KeyShape(fill: Palette.keyFunction))
                } else {
                    KeyButton(fill: Palette.keyFunction, action: model.nextKeyboard) {
                        Text("ABC")
                    }
                    .frame(width: 64)
                    .accessibilityLabel("Next keyboard")
                }
                KeyButton(fill: Palette.key, action: model.insertSpace) {
                    Text("space")
                }
                PressKey(fill: Palette.keyFunction, onPress: model.pressDelete, onRelease: model.releaseDelete) {
                    Image(systemName: "delete.left")
                }
                .frame(width: 56)
                .accessibilityLabel("Delete")
                KeyButton(fill: Palette.keyFunction, action: model.insertReturn) {
                    Image(systemName: "return.left")
                }
                .frame(width: 72)
                .accessibilityLabel("Return")
            }
            .frame(height: 46)
        }
        .padding(6)
        .background(Palette.tray)
    }

    private var status: StatusChip.Status {
        switch model.mode {
        // The voice control already says where the switch is.
        case .needsFullAccess: return .caution("Full Access off")
        case .capturing: return .recording
        case .transcribing: return .transcribing
        default: break
        }
        if model.lastRequestFailed { return .caution("Scrawl didn't respond") }
        if let notice = model.notice { return .caution(notice) }
        switch model.mode {
        case .loading: return .loading
        case .ready: return .ready
        default: return model.micIsPaused ? .paused(model.micOffReason) : .off(model.micOffReason)
        }
    }

    /// One chip at most: Cancel while recording, else Undo or Retry when they apply, else the style.
    @ViewBuilder
    private var contextualChip: some View {
        if case .capturing = model.mode {
            Button(action: model.cancel) {
                HStack(spacing: 5) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Cancel")
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.ink2)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .chipHitArea()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel recording")
        } else if model.lastRequestFailed {
            RaisedChip(title: "Retry", symbol: "arrow.clockwise") { model.retry(openURL: openURL) }
                .accessibilityLabel("Retry dictation")
        } else if model.canUndo {
            RaisedChip(title: "Undo", symbol: "arrow.uturn.backward", action: model.undo)
                .accessibilityLabel("Undo last dictation")
        } else if let style = model.appStyle {
            StyleChip(style: style, isCustom: model.appStyleIsCustom, action: model.cycleStyle)
        }
    }
}

/// The mic state, or the latest problem. Shape and color both change, so color is never the only cue.
private struct StatusChip: View {
    enum Status: Equatable {
        case off(String?)
        case paused(String?)
        case loading
        case ready
        case recording
        case transcribing
        case caution(String)
    }

    let status: Status

    var body: some View {
        HStack(spacing: 6) {
            glyph
                .frame(width: 10, height: 10)
            Text(text)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(color)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    private var text: String {
        switch status {
        case let .off(reason): reason ?? "Mic off"
        case let .paused(reason): reason ?? "Mic paused"
        case .loading: "Mic on · loading model"
        case .ready: "Mic on"
        case .recording: "Recording"
        case .transcribing: "Transcribing"
        case let .caution(message): message
        }
    }

    private var color: Color {
        switch status {
        case .recording: Palette.ink
        case .caution: Palette.caution
        default: Palette.ink2
        }
    }

    @ViewBuilder
    private var glyph: some View {
        switch status {
        case .off:
            Circle().strokeBorder(lineWidth: 1.5)
        case .paused:
            Image(systemName: "pause.circle")
                .font(.system(size: 11, weight: .semibold))
        case .loading:
            ZStack {
                Circle().strokeBorder(Palette.ready, lineWidth: 1.5)
                HalfDisc().fill(Palette.ready)
            }
        case .ready:
            Circle().fill(Palette.ready)
        case .recording:
            RoundedRectangle(cornerRadius: 2.5).fill(Palette.coral)
        case .transcribing:
            ProgressView()
                .controlSize(.mini)
                .tint(Palette.ink2)
        case .caution:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
        }
    }
}

/// The right half of a circle: loading is half of ready.
private struct HalfDisc: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY),
            radius: rect.width / 2,
            startAngle: .degrees(-90),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.closeSubpath()
        return path
    }
}

/// Undo and Retry: a key-colored chip, raised like a key because it acts on the text.
private struct RaisedChip: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                Text(title)
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(
                Capsule()
                    .fill(Palette.key)
                    .shadow(color: Palette.keyShadow, radius: 0, x: 0, y: 1)
            )
            .chipHitArea()
        }
        .buttonStyle(.plain)
    }
}

/// The current app's writing style. Tap to cycle; quieter text means the app follows the
/// default style rather than its own.
private struct StyleChip: View {
    let style: WritingStyle
    let isCustom: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text("Aa")
                    .fontWeight(.bold)
                    .kerning(-0.5)
                // As wide as the longest name, so the chip stays put under a finger that taps
                // through the styles.
                ZStack {
                    ForEach(WritingStyle.allCases, id: \.self) {
                        Text($0.displayName).hidden()
                    }
                    Text(style.displayName)
                        .id(style)
                        .transition(.opacity)
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(isCustom ? Palette.ink : Palette.ink2)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Palette.fill3, in: Capsule())
            .chipHitArea()
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.15), value: style)
        .animation(.easeOut(duration: 0.15), value: isCustom)
        .accessibilityLabel("Writing style for this app")
        .accessibilityValue(style.displayName)
        .accessibilityHint("Changes how dictations in this app are punctuated.")
    }
}

private extension View {
    /// Chips are 30pt tall to fit the top bar, but take touches across 44pt.
    func chipHitArea() -> some View {
        padding(.vertical, 7)
            .contentShape(Rectangle())
            .padding(.vertical, -7)
    }
}

/// The biggest thing on the keyboard. The whole surface is the mic: tap for hands-free, hold to
/// talk and release to insert.
private struct VoiceControl: View {
    let mode: KeyboardMode
    let onPress: () -> Void
    let onRelease: () -> Void
    let onAbandon: () -> Void

    private struct Press {
        var startedAt: Date
        /// Only a press that starts the recording turns into hold-to-talk.
        var startsRecording: Bool
    }

    @State private var press: Press?

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { surface }
            .scaleEffect(press != nil && !isRecording ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: press != nil)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(mode == .transcribing ? [] : .isButton)
            .accessibilityAction {
                onPress()
                onRelease()
            }
            // Outside the accessibility element: its label changes as recording starts, and
            // SwiftUI rebuilds what it wraps, which would drop the finger's touch mid-hold.
            .overlay {
                TouchKey(
                    onPress: {
                        press = Press(startedAt: Date(), startsRecording: mode == .ready || mode == .loading)
                        onPress()
                    },
                    onRelease: {
                        press = nil
                        onRelease()
                    },
                    onAbandon: {
                        press = nil
                        onAbandon()
                    }
                )
                .allowsHitTesting(mode != .transcribing)
                .accessibilityHidden(true)
            }
    }

    private var isRecording: Bool {
        if case .capturing = mode { return true }
        return false
    }

    @ViewBuilder
    private var surface: some View {
        let shape = RoundedRectangle(cornerRadius: 14)
        switch mode {
        case .capturing:
            shape
                .fill(Palette.recordField)
                .overlay(shape.strokeBorder(Palette.coral, lineWidth: 1.5))
        case .transcribing:
            Color.clear
        default:
            shape
                .fill(Palette.voiceSurface)
                .shadow(color: Palette.keyShadow, radius: 0, x: 0, y: 1)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .needsArm:
            prompt(
                label: "Turn on mic",
                sub: "Scrawl opens for a moment.\nRecording starts when you come back."
            ) {
                FlatLine()
                    .stroke(Palette.ink2, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [1, 5]))
                    .frame(width: 176, height: 36)
            }
        case .needsFullAccess:
            prompt(label: "Allow Full Access", sub: "Settings › General › Keyboard › Keyboards › Scrawl") {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(Palette.caution)
            }
        case .ready:
            prompt(label: "Tap to talk", sub: "or hold for quick dictation") { mark }
        case .loading:
            prompt(label: "Tap to talk", sub: "Tap or hold — words appear once the model loads") { mark }
        case let .capturing(startedAt):
            recording(startedAt: startedAt)
        case .transcribing:
            prompt(label: nil, sub: "Transcribing on this iPhone…") {
                WaveLine(amplitude: 0.35, lineWidth: 2)
                    .stroke(Palette.ink3, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .frame(width: 150, height: 30)
            }
        }
    }

    private var mark: some View {
        WaveLine(amplitude: 0.85, lineWidth: 2.2)
            .stroke(Palette.ink, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            .frame(width: 176, height: 36)
    }

    private func prompt(label: String?, sub: String, @ViewBuilder mark: () -> some View) -> some View {
        VStack(spacing: 10) {
            mark()
            VStack(spacing: 2) {
                if let label {
                    Text(label)
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(Palette.ink)
                }
                Text(sub)
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.ink2)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
        }
        .padding(.horizontal, 16)
    }

    /// Ticks four times a second so a press shows as a hold once it passes the hold threshold.
    private func recording(startedAt: Date) -> some View {
        TimelineView(.periodic(from: startedAt, by: 0.25)) { context in
            let holding = isHolding(at: context.date)
            VStack(spacing: 0) {
                HStack {
                    Text(Duration.seconds(max(0, context.date.timeIntervalSince(startedAt))).formatted(.time(pattern: .minuteSecond)))
                    Spacer()
                    Text(holding ? "Hold" : "Hands-free")
                }
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Palette.onGraphite2)
                Spacer(minLength: 0)
                // A still line until the app sends live levels; it never moves on its own.
                WaveLine(amplitude: 0.6, cycles: 11, lineWidth: 2.4)
                    .stroke(Palette.coral, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                    .frame(height: 62)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    if !holding {
                        Image(systemName: "checkmark")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(Palette.coral)
                    }
                    Text(holding ? "Release to insert" : "Tap anywhere to finish")
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(Palette.onGraphite)
                }
            }
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 14, trailing: 16))
        }
    }

    private func isHolding(at date: Date) -> Bool {
        guard let press, press.startsRecording else { return false }
        return date.timeIntervalSince(press.startedAt) >= KeyboardClient.holdThreshold
    }

    private var accessibilityText: String {
        switch mode {
        case .needsFullAccess: "Allow Full Access"
        case .needsArm: "Turn on mic. Opens Scrawl."
        case .ready, .loading: "Start dictation"
        case .capturing: isHolding(at: Date()) ? "Recording. Release to insert." : "Recording. Tap to finish and insert."
        case .transcribing: "Transcribing"
        }
    }
}

/// A key's face: rounded, with the 1pt edge underneath.
private struct KeyShape: View {
    let fill: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(fill)
            .shadow(color: Palette.keyShadow, radius: 0, x: 0, y: 1)
    }
}

private struct KeyFace<Label: View>: View {
    let fill: Color
    let isPressed: Bool
    let label: Label

    var body: some View {
        label
            .font(.system(size: 16))
            .imageScale(.large)
            .foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(KeyShape(fill: isPressed ? pressedFill : fill))
            .contentShape(Rectangle())
    }

    /// Letter keys darken when pressed; function keys light up to a letter key, like the system.
    private var pressedFill: Color {
        fill == Palette.key ? Palette.keyPressed : Palette.key
    }
}

/// Like `KeyButton`, but reports press and release separately for autorepeat (delete). Treats an
/// abandoned touch (finger dragged off) the same as a release, so a repeat never gets stuck on.
private struct PressKey<Label: View>: View {
    let fill: Color
    let onPress: () -> Void
    let onRelease: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var isPressed = false

    var body: some View {
        KeyFace(fill: fill, isPressed: isPressed, label: label())
            .overlay(
                TouchKey(
                    onPress: {
                        isPressed = true
                        onPress()
                    },
                    onRelease: {
                        isPressed = false
                        onRelease()
                    },
                    onAbandon: {
                        isPressed = false
                        onRelease()
                    }
                )
            )
    }
}

private struct KeyButton<Label: View>: View {
    let fill: Color
    let action: @MainActor () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button(action: action) {
            label()
        }
        .buttonStyle(KeyButtonStyle(fill: fill))
    }
}

private struct KeyButtonStyle: ButtonStyle {
    let fill: Color

    func makeBody(configuration: Configuration) -> some View {
        KeyFace(fill: fill, isPressed: configuration.isPressed, label: configuration.label)
    }
}

/// The system globe key: `handleInputModeList(from:with:)` gives the standard tap-to-switch and
/// hold-for-list behavior, which needs a real `UIButton` target.
private struct GlobeKey: UIViewRepresentable {
    weak var controller: UIInputViewController?

    func makeUIView(context _: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: "globe"), for: .normal)
        button.tintColor = UIColor(Palette.ink)
        button.accessibilityLabel = "Next keyboard"
        if let controller {
            button.addTarget(
                controller,
                action: #selector(UIInputViewController.handleInputModeList(from:with:)),
                for: .allTouchEvents
            )
        }
        return button
    }

    func updateUIView(_: UIButton, context _: Context) {}
}
