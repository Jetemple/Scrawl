import UIKit

/// Looks up which app hosts this keyboard extension, so the arm URL can carry a breadcrumb back.
/// No public API exposes this; `_hostBundleID` is a private property on some system view
/// controllers (and sometimes their parent) that has existed across recent iOS versions but is
/// not guaranteed. Fails safe to `nil`.
enum HostApp {
    struct Lookup {
        var bundleID: String?
        var via: String
    }

    @MainActor
    static func lookUp(from controller: UIInputViewController) -> Lookup {
        if let bundleID = value(from: controller) {
            return Lookup(bundleID: bundleID, via: "controller")
        }
        if let parent = controller.parent, let bundleID = value(from: parent) {
            return Lookup(bundleID: bundleID, via: "parent")
        }
        return Lookup(bundleID: nil, via: "none")
    }

    private static func value(from object: NSObject) -> String? {
        let key = "_hostBundleID"
        guard object.responds(to: NSSelectorFromString(key)) else { return nil }
        return object.value(forKey: key) as? String
    }
}
