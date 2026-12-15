import Foundation

/// Transcripts and the optional post-process command (which often carries an API key) are written
/// by this app alone. The default umask leaves them world-readable; keep them owner-only.
public enum PrivateFile {
    public static func write(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        let directory = url.deletingLastPathComponent()
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try data.write(to: url, options: .atomic)
        // Atomic writes rename a new file into place, so the mode must be set afterwards.
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
