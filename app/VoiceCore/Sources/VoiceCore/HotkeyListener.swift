/// Quartz can return a port with the key events stripped out. Check both the
/// current permission and the running listener before claiming the key is ready.
public protocol HotkeyListener: AnyObject {
    var isEnabled: Bool { get }
    func start() -> Bool
    func stop()
}

public extension HotkeyListener {
    /// Recheck on every permission poll. Never prompt from this path.
    func refresh(inputMonitoring: Bool) -> Bool {
        guard inputMonitoring else {
            stop()
            return false
        }
        if isEnabled { return true }
        // Discard any disabled port so a new grant gets a fresh event mask.
        stop()
        guard start(), isEnabled else {
            stop()
            return false
        }
        return true
    }
}
