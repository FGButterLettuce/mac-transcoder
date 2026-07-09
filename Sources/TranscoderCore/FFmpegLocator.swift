import Foundation

public enum FFmpegLocator {
    /// Finds a binary by name, preferring the app bundle's Resources
    /// directory (the shipped location once packaged as a real .app),
    /// falling back to Homebrew's install locations (for `swift run`
    /// during development, where there is no bundle). Returns nil if the
    /// binary isn't found anywhere, so callers can show a clear error
    /// instead of attempting to launch a nonexistent path.
    public static func locate(
        binaryName: String,
        bundleResourcePath: String?,
        fallbackDirectories: [String] = ["/opt/homebrew/bin", "/usr/local/bin"],
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> String? {
        var candidates: [String] = []
        if let bundleResourcePath {
            candidates.append(bundleResourcePath + "/" + binaryName)
        }
        candidates += fallbackDirectories.map { $0 + "/" + binaryName }
        return candidates.first(where: fileExists)
    }
}
