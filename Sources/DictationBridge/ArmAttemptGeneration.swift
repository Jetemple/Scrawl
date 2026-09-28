/// Invalidates asynchronous mic-arm work when the host is disarmed or its scene disconnects.
public struct ArmAttemptGeneration: Sendable {
    public private(set) var current: UInt64 = 0

    public init() {}

    public mutating func invalidate() {
        current &+= 1
    }

    public func isCurrent(_ attempt: UInt64) -> Bool {
        current == attempt
    }
}
