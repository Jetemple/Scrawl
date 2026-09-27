import UIKit

/// Opens a URL from the keyboard extension. `UIApplication.open` is unavailable to extensions and
/// the bare `openURL:` selector returns NO on iOS 18, so walk the responder chain to the
/// extension's `UIApplication` and call `openURL:options:completionHandler:` through its method
/// implementation.
enum AppLauncher {
    private typealias OpenURLFunction = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void

    @MainActor
    static func open(_ url: URL, from responder: UIResponder) -> Bool {
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        var candidate: UIResponder? = responder
        while let current = candidate {
            if current is UIApplication, let method = class_getInstanceMethod(type(of: current), selector) {
                let function = unsafeBitCast(method_getImplementation(method), to: OpenURLFunction.self)
                function(current, selector, url as NSURL, NSDictionary(), nil)
                return true
            }
            candidate = current.next
        }
        return false
    }
}
