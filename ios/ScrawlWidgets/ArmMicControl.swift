import AppIntents
import SwiftUI
import WidgetKit

/// A Control Center, Lock Screen, and Action Button control that turns the mic on.
struct ArmMicControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.jetemple.scrawl.mobile.arm-mic") {
            ControlWidgetButton(action: ArmMicIntent()) {
                Label("Scrawl Mic", systemImage: "mic.fill")
            }
        }
        .displayName("Scrawl Mic")
        .description("Turns on the Scrawl mic for dictation.")
    }
}
