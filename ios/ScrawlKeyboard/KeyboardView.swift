import DictationBridge
import SwiftUI
import UIKit
import WritingStyle

struct KeyboardView: View {
    @ObservedObject var model: KeyboardModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(model.statusText ?? " ")
                    .font(.footnote)
                    .foregroundStyle(model.lastRequestFailed ? .red : .secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                if model.lastRequestFailed {
                    Button("Retry") { model.retry(openURL: openURL) }
                        .font(.footnote.weight(.semibold))
                        .buttonStyle(.plain)
                        .foregroundColor(.accentColor)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 34)
            ZStack {
                MicButton(
                    mode: model.mode,
                    onPress: model.pressMic,
                    onRelease: { model.releaseMic(openURL: openURL) },
                    onAbandon: model.abandonMic
                )
                if let style = model.appStyle {
                    HStack {
                        StyleChip(style: style, isCustom: model.appStyleIsCustom, action: model.cycleStyle)
                        Spacer()
                    }
                    .padding(.leading, 16)
                }
                if case .capturing = model.mode {
                    HStack {
                        Spacer()
                        Button(action: model.cancel) {
                            Image(systemName: "xmark")
                                .font(.title3.weight(.semibold))
                                .frame(width: 48, height: 48)
                                .background(KeyStyle.functionFill, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Cancel recording")
                    }
                    .padding(.trailing, 24)
                } else if model.canUndo {
                    HStack {
                        Spacer()
                        Button(action: model.undo) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.title3.weight(.semibold))
                                .frame(width: 48, height: 48)
                                .background(KeyStyle.functionFill, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Undo last dictation")
                    }
                    .padding(.trailing, 24)
                }
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: 6) {
                if model.showsGlobe {
                    GlobeKey(controller: model.controller)
                        .frame(width: 48)
                        .background(KeyStyle.functionFill, in: RoundedRectangle(cornerRadius: 6))
                }
                KeyButton(fill: KeyStyle.keyFill, action: model.insertSpace) {
                    Text("space")
                }
                PressKey(fill: KeyStyle.functionFill, onPress: model.pressDelete, onRelease: model.releaseDelete) {
                    Image(systemName: "delete.left")
                }
                .frame(width: 60)
                .accessibilityLabel("Delete")
                KeyButton(fill: KeyStyle.functionFill, action: model.insertReturn) {
                    Image(systemName: "return")
                }
                .frame(width: 72)
                .accessibilityLabel("Return")
            }
            .frame(height: 46)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
    }
}

private enum KeyStyle {
    static let keyFill = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.42, alpha: 1) : .white
    })
    static let functionFill = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.27, alpha: 1) : UIColor(white: 0.68, alpha: 1)
    })
    /// The macOS brand coral, used as the mic button's ring when ready.
    static let coral = Color(
        red: ScrawlBrand.coral.red,
        green: ScrawlBrand.coral.green,
        blue: ScrawlBrand.coral.blue
    )
    /// Near-black mic button fill, so the coral ring reads clearly in both modes and the
    /// solid-red recording state stays unmistakable.
    static let readyFill = Color(white: 0.22)
}

/// The current app's writing style. Tap to cycle; secondary text means the app follows the
/// default style rather than its own.
private struct StyleChip: View {
    let style: WritingStyle
    let isCustom: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "textformat")
                Text(style.displayName)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(isCustom ? .primary : .secondary)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(KeyStyle.functionFill, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Writing style for this app")
        .accessibilityValue(style.displayName)
        .accessibilityHint("Changes how dictations in this app are punctuated.")
    }
}

private struct MicButton: View {
    let mode: KeyboardMode
    let onPress: () -> Void
    let onRelease: () -> Void
    let onAbandon: () -> Void
    @State private var isPressed = false

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(fill)
                    .frame(width: 84, height: 84)
                    .scaleEffect(isPressed ? 0.94 : 1)
                if mode == .ready || mode == .loading {
                    Circle()
                        .stroke(KeyStyle.coral, lineWidth: 4)
                        .frame(width: 84, height: 84)
                        .scaleEffect(isPressed ? 0.94 : 1)
                }
                icon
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
                        onAbandon()
                    }
                )
                .frame(width: 84, height: 84)
                .allowsHitTesting(mode != .transcribing)
            }
            caption
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            onPress()
            onRelease()
        }
    }

    private var fill: Color {
        switch mode {
        // Loading looks ready: recording works while the model loads, and the status line
        // above says the words will take a moment.
        case .ready, .loading: KeyStyle.readyFill
        case .capturing: .red
        case .needsArm, .needsFullAccess, .transcribing: Color(uiColor: .systemGray3)
        }
    }

    @ViewBuilder
    private var icon: some View {
        switch mode {
        case .transcribing:
            ProgressView()
                .tint(.white)
        default:
            Image(systemName: symbolName)
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(.white)
        }
    }

    private var symbolName: String {
        switch mode {
        case .needsFullAccess: "exclamationmark.triangle.fill"
        case .needsArm: "mic.slash.fill"
        case .ready, .transcribing, .loading: "mic.fill"
        case .capturing: "stop.fill"
        }
    }

    @ViewBuilder
    private var caption: some View {
        switch mode {
        case .needsFullAccess:
            Text("Allow Full Access")
        case .needsArm:
            Text("Open Scrawl")
        case .ready, .loading:
            Text("Tap or hold to dictate")
        case let .capturing(startedAt):
            TimelineView(.periodic(from: startedAt, by: 1)) { context in
                Text(Duration.seconds(max(0, context.date.timeIntervalSince(startedAt))).formatted(.time(pattern: .minuteSecond)))
            }
        case .transcribing:
            Text("Transcribing…")
        }
    }

    private var accessibilityText: String {
        switch mode {
        case .needsFullAccess: "Allow Full Access"
        case .needsArm: "Open Scrawl to turn on the mic"
        case .ready, .loading: "Start dictation"
        case .capturing: "Stop dictation"
        case .transcribing: "Transcribing"
        }
    }
}

/// Like `KeyButton`, but reports press and release separately for autorepeat (delete). Treats an
/// abandoned touch (finger dragged off) the same as a release, so a repeat never gets stuck on.
private struct PressKey<Label: View>: View {
    let fill: Color
    let onPress: () -> Void
    let onRelease: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        label()
            .font(.body)
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(fill, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .overlay(TouchKey(onPress: onPress, onRelease: onRelease, onAbandon: onRelease))
    }
}

private struct KeyButton<Label: View>: View {
    let fill: Color
    let action: @MainActor () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button(action: action) {
            label()
                .font(.body)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(fill, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The system globe key: `handleInputModeList(from:with:)` gives the standard tap-to-switch and
/// hold-for-list behavior, which needs a real `UIButton` target.
private struct GlobeKey: UIViewRepresentable {
    weak var controller: UIInputViewController?

    func makeUIView(context _: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: "globe"), for: .normal)
        button.tintColor = .label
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
