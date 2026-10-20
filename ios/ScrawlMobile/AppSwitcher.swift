import DictationBridge
import UIKit

/// Bounces back to whichever app was in front before Scrawl was opened to arm the mic. Two
/// routes, tried in order, both private API and both guarded to fail safe:
/// 1. The system's own "back" breadcrumb (`_systemNavigationAction`), the same one iOS shows
///    as "< Notes" in the status bar when an app was opened via a system action.
/// 2. `LSApplicationWorkspace`, which can open another app by bundle id directly.
enum AppSwitcher {
    enum Route: String {
        case breadcrumb
        case workspace
    }

    private typealias SendResponseFunction = @convention(c) (AnyObject, Selector, UInt) -> Void
    private typealias BundleIDForDestinationFunction = @convention(c) (AnyObject, Selector, UInt) -> Unmanaged<NSString>?
    private typealias OpenApplicationFunction = @convention(c) (AnyObject, Selector, NSString) -> Bool

    /// The destination index for "the app that opened this one". iOS's `UISystemNavigationAction`
    /// enumerates destinations starting at 0 for the immediate predecessor.
    private static let previousAppDestination: UInt = 0

    @MainActor
    static func returnToPreviousApp(fallbackBundleID: String?) async -> Route? {
        if breadcrumbBundleID() != nil, sendBreadcrumb() {
            return .breadcrumb
        }
        if let fallbackBundleID, ArmLink.isReturnable(fallbackBundleID), await openViaWorkspace(fallbackBundleID) {
            return .workspace
        }
        return nil
    }

    /// Diagnostic only: which app the breadcrumb would return to, if any. Nil when the breadcrumb
    /// API is unavailable or has no destination 0 (no predecessor app, e.g. launched from
    /// Springboard).
    @MainActor
    static func breadcrumbBundleID() -> String? {
        guard let application = navigationActionObject() else { return nil }
        let selector = NSSelectorFromString("destinations")
        guard application.responds(to: selector) else { return nil }
        let destinations = application.perform(selector)?.takeUnretainedValue() as? [UInt] ?? []
        guard destinations.contains(previousAppDestination) else { return nil }
        let bundleSelector = NSSelectorFromString("bundleIdForDestination:")
        guard let method = class_getInstanceMethod(type(of: application), bundleSelector) else { return nil }
        let function = unsafeBitCast(method_getImplementation(method), to: BundleIDForDestinationFunction.self)
        return function(application, bundleSelector, previousAppDestination)?.takeUnretainedValue() as String?
    }

    @MainActor
    private static func sendBreadcrumb() -> Bool {
        guard let application = navigationActionObject() else { return false }
        let selector = NSSelectorFromString("sendResponseForDestination:")
        guard let method = class_getInstanceMethod(type(of: application), selector) else { return false }
        let function = unsafeBitCast(method_getImplementation(method), to: SendResponseFunction.self)
        function(application, selector, previousAppDestination)
        return true
    }

    /// `UIApplication.shared.value(forKey: "_systemNavigationAction")` gives a
    /// `UISystemNavigationAction`. Not documented; guarded by `responds(to:)`.
    @MainActor
    private static func navigationActionObject() -> AnyObject? {
        let app = UIApplication.shared
        let key = "_systemNavigationAction"
        guard app.responds(to: NSSelectorFromString(key)) else { return nil }
        return app.value(forKey: key) as AnyObject?
    }

    /// `openApplicationWithBundleID:` waits on a synchronous XPC reply until the other app is in
    /// front, over a second on device. Off the main thread, so Scrawl does not hang while iOS
    /// switches apps.
    private static func openViaWorkspace(_ bundleID: String) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: openViaWorkspaceBlocking(bundleID))
            }
        }
    }

    private static func openViaWorkspaceBlocking(_ bundleID: String) -> Bool {
        guard let workspaceClass = NSClassFromString("LSApplicationWorkspace") else { return false }
        let defaultWorkspaceSelector = NSSelectorFromString("defaultWorkspace")
        guard (workspaceClass as AnyObject).responds(to: defaultWorkspaceSelector),
              let workspace = (workspaceClass as AnyObject).perform(defaultWorkspaceSelector)?.takeUnretainedValue()
        else { return false }
        let openSelector = NSSelectorFromString("openApplicationWithBundleID:")
        guard let method = class_getInstanceMethod(type(of: workspace), openSelector) else { return false }
        let function = unsafeBitCast(method_getImplementation(method), to: OpenApplicationFunction.self)
        return function(workspace, openSelector, bundleID as NSString)
    }
}
