import Foundation

/// The URL the keyboard opens to arm the mic, and (for the auto-return experiment) who to bounce
/// back to. `returnTo` is the host app's bundle id and `via` says how it was found
/// ("controller", "parent", or "none"), both purely diagnostic on the app side.
public enum ArmLink {
    private static let returnToKey = "returnTo"
    private static let viaKey = "via"

    /// `via` is always attached (it is the keyboard's diagnostic report, including failure
    /// stages like `controller-no-pid-parent-no-pkservice`); `returnTo` only when it holds a
    /// returnable bundle id, since the app hands that id to a private API.
    public static func url(returnTo bundleID: String?, via: String) -> URL {
        var components = URLComponents(url: BridgeConstants.armURL, resolvingAgainstBaseURL: false)
        var items = [URLQueryItem(name: viaKey, value: via)]
        if let bundleID, isReturnable(bundleID) {
            items.insert(URLQueryItem(name: returnToKey, value: bundleID), at: 0)
        }
        components?.queryItems = items
        return components?.url ?? BridgeConstants.armURL
    }

    public static func isArm(_ url: URL) -> Bool {
        url.scheme == BridgeConstants.urlScheme && url.host == BridgeConstants.armHost
    }

    public static func returnBundleID(in url: URL) -> String? {
        queryValue(returnToKey, in: url).flatMap { isReturnable($0) ? $0 : nil }
    }

    public static func via(in url: URL) -> String? {
        queryValue(viaKey, in: url)
    }

    private static func queryValue(_ name: String, in url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first { $0.name == name }?
            .value
    }

    /// A defensive filter before this id is ever handed to a private API: at least two non-empty
    /// dot-separated parts, ASCII letters/digits/`.`/`-` only, and never Scrawl's own id (the
    /// breadcrumb should never point back at ourselves).
    public static func isReturnable(_ bundleID: String) -> Bool {
        guard !bundleID.hasPrefix("com.jetemple.scrawl") else { return false }
        let parts = bundleID.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty }) else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        return bundleID.unicodeScalars.allSatisfy { allowed.contains($0) }
    }
}
