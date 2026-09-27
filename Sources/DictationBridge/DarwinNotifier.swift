import Foundation

/// `BridgeSignaling` over the Darwin notify center. Delivers across processes on one device
/// (app and keyboard extension) and within a single process. Handlers run on the main thread.
public final class DarwinNotifier: BridgeSignaling {
    private let namespace: String
    private let center: CFNotificationCenter = CFNotificationCenterGetDarwinNotifyCenter()
    private let lock = NSLock()
    private var handlers: [String: [() -> Void]] = [:]

    public init(namespace: String = BridgeConstants.signalNamespace) {
        self.namespace = namespace
    }

    deinit {
        CFNotificationCenterRemoveEveryObserver(center, Unmanaged.passUnretained(self).toOpaque())
    }

    public func post(_ signal: BridgeSignal) {
        let name = signal.notificationName(namespace: namespace)
        CFNotificationCenterPostNotification(center, CFNotificationName(name as CFString), nil, nil, true)
    }

    public func observe(_ signal: BridgeSignal, handler: @escaping () -> Void) {
        let name = signal.notificationName(namespace: namespace)
        lock.lock()
        let isFirstHandler = handlers[name] == nil
        handlers[name, default: []].append(handler)
        lock.unlock()
        guard isFirstHandler else { return }
        CFNotificationCenterAddObserver(
            center,
            Unmanaged.passUnretained(self).toOpaque(),
            darwinNotifierCallback,
            name as CFString,
            nil,
            .deliverImmediately
        )
    }

    fileprivate func deliver(_ name: String) {
        lock.lock()
        let matching = handlers[name] ?? []
        lock.unlock()
        matching.forEach { $0() }
    }
}

private let darwinNotifierCallback: CFNotificationCallback = { _, observer, name, _, _ in
    guard let observer, let name else { return }
    Unmanaged<DarwinNotifier>.fromOpaque(observer).takeUnretainedValue().deliver(name.rawValue as String)
}
