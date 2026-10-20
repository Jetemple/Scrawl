import Foundation

/// Payload-less cross-process signals between the keyboard extension and the container app.
/// Darwin notifications carry no data, so anything with data travels through the App Group
/// files (`SharedStateStore`, `ResultMailbox`).
public enum BridgeSignal: String, CaseIterable, Sendable {
    case startCapture
    case stopCapture
    case cancelCapture
    case stateChanged
    case resultReady
    /// Posted by the Live Activity's Turn Off button, from whichever process iOS runs it in.
    case disarm

    public func notificationName(namespace: String) -> String {
        "\(namespace).\(rawValue)"
    }
}

public protocol BridgeSignaling: AnyObject {
    func post(_ signal: BridgeSignal)
    func observe(_ signal: BridgeSignal, handler: @escaping () -> Void)
}

public enum BridgeConstants {
    public static let appGroupID = "group.com.jetemple.scrawl"
    public static let keyboardBundleID = "com.jetemple.scrawl.mobile.keyboard"
    public static let signalNamespace = "com.jetemple.scrawl.bridge"
    public static let urlScheme = "scrawl"
    public static let armHost = "arm"
    public static let armURL = URL(string: "scrawl://arm")!

    /// Nil when the App Group entitlement is missing from the signed build.
    public static func appGroupDirectory() -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }
}
