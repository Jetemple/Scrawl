import ActivityKit
import DictationBridge

/// The mic's Live Activity. Nothing is fixed for its lifetime, so every field lives in
/// `ActivitySnapshot`, which DictationBridge owns so its mapping is tested on the Mac.
/// Compiled into both the app (which starts it) and ScrawlWidgets (which draws it).
struct ScrawlActivityAttributes: ActivityAttributes {
    typealias ContentState = ActivitySnapshot
}
