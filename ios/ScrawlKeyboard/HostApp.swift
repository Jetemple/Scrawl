import DictationBridge
import ObjectiveC
import UIKit

/// Looks up which app hosts this keyboard extension, so the arm URL can carry a breadcrumb back.
/// No public API exposes this. `controller.parent` is a `_UIViewServiceViewControllerOperator`,
/// which carries `_hostBundleID` and `_hostPID` as plain ivars (not Objective-C properties), so
/// `_hostBundleID` is read directly via KVC first and rejected when it contains a sentinel or
/// otherwise invalid id. The `_hostPID` into `PKService`'s
/// personalities table and out through libxpc's `xpc_connection_copy_bundle_id` (the same chain
/// KeyboardHostBundleID's LegacyHostResolver uses) is the fallback for hosts that don't carry
/// `_hostBundleID` directly. Every step is guarded to fail safe to `nil`. When nothing is found,
/// `via` carries the failure stage per object (`no-pid`, `no-pkservice`, ...) so device
/// diagnostics say exactly which link broke instead of just `none`.
enum HostApp {
    struct Lookup {
        var bundleID: String?
        var via: String
    }

    private typealias CopyBundleIDFunction = @convention(c) (AnyObject) -> UnsafePointer<CChar>?

    @MainActor
    static func lookUp(from controller: UIInputViewController) -> Lookup {
        switch resolveStage(from: controller) {
        case let .found(bundleID):
            return Lookup(bundleID: bundleID, via: "controller")
        case let .failed(stage):
            guard let parent = controller.parent else {
                return Lookup(bundleID: nil, via: "controller-\(stage)-no-parent")
            }
            switch resolveStage(from: parent) {
            case let .found(bundleID):
                return Lookup(bundleID: bundleID, via: "parent")
            case let .failed(parentStage):
                return Lookup(bundleID: nil, via: "controller-\(stage)-parent-\(parentStage)")
            }
        }
    }

    private enum Outcome {
        case found(String)
        case failed(String)
    }

    /// `responds(to:)` only sees Objective-C methods; `_hostBundleID`/`_hostPID` are plain
    /// ivars with no accessor, so presence has to be checked via the runtime directly.
    private static func hasIvar(_ object: NSObject, named name: String) -> Bool {
        class_getInstanceVariable(type(of: object), name) != nil
    }

    private static func resolveStage(from object: NSObject) -> Outcome {
        if hasIvar(object, named: "_hostBundleID"),
           let bundleID = object.value(forKey: "_hostBundleID") as? String,
           ArmLink.isReturnable(bundleID) {
            return .found(bundleID)
        }
        let serviceKey = NSSelectorFromString("defaultService")
        let personalitiesKey = NSSelectorFromString("personalities")
        let connectionKey = NSSelectorFromString("connection")
        let xpcConnectionKey = NSSelectorFromString("_xpcConnection")
        guard hasIvar(object, named: "_hostPID") || object.responds(to: NSSelectorFromString("_hostPID")),
              let pid = object.value(forKey: "_hostPID")
        else { return .failed("no-pid") }
        guard let serviceClass = NSClassFromString("PKService") as? NSObjectProtocol,
              serviceClass.responds(to: serviceKey),
              let service = serviceClass.perform(serviceKey)?.takeUnretainedValue() as? NSObjectProtocol,
              service.responds(to: personalitiesKey),
              let personalities = service.perform(personalitiesKey)?.takeUnretainedValue() as? NSDictionary
        else { return .failed("no-pkservice") }
        guard let ownBundleID = Bundle.main.bundleIdentifier,
              let byPID = personalities.object(forKey: ownBundleID) as? NSDictionary,
              let info = byPID.object(forKey: pid) as? NSObjectProtocol
        else { return .failed("no-entry") }
        guard info.responds(to: connectionKey),
              let connection = info.perform(connectionKey)?.takeUnretainedValue() as? NSObjectProtocol,
              connection.responds(to: xpcConnectionKey),
              let xpcConnection = connection.perform(xpcConnectionKey)?.takeUnretainedValue()
        else { return .failed("no-connection") }
        switch bundleID(of: xpcConnection) {
        case let .found(bundleID):
            return .found(bundleID)
        case let .failed(stage):
            return .failed(stage)
        }
    }

    /// Asks libxpc for the bundle id behind an XPC connection. Resolved via dlopen/dlsym so
    /// there is no static link; nil at every step. The returned string is a copy, so it is freed.
    private static func bundleID(of xpcConnection: AnyObject) -> Outcome {
        guard let handle = dlopen("/usr/lib/libc.dylib", RTLD_NOW) else { return .failed("no-libc") }
        defer { dlclose(handle) }
        guard let sym = dlsym(handle, "xpc_connection_copy_bundle_id") else { return .failed("no-symbol") }
        let copyBundleID = unsafeBitCast(sym, to: CopyBundleIDFunction.self)
        guard let cstr = copyBundleID(xpcConnection) else { return .failed("no-xpc-bid") }
        defer { free(UnsafeMutableRawPointer(mutating: cstr)) }
        let result = String(cString: cstr)
        return result.isEmpty ? .failed("empty-bid") : .found(result)
    }
}
