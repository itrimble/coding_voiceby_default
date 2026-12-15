import Foundation

/// Whether this process runs inside the App Sandbox. The container variable is set by the system
/// for every sandboxed launch; tests and the benchmark run without it.
public enum Sandbox {
    public static var isActive: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }
}
