import XCTest
@testable import TranscoderCore

final class FFmpegLocatorTests: XCTestCase {
    func test_prefersBundleResourcePath_whenItExists() {
        let found = FFmpegLocator.locate(
            binaryName: "ffmpeg",
            bundleResourcePath: "/App/Contents/Resources",
            fallbackDirectories: ["/opt/homebrew/bin"],
            fileExists: { $0 == "/App/Contents/Resources/ffmpeg" || $0 == "/opt/homebrew/bin/ffmpeg" }
        )
        XCTAssertEqual(found, "/App/Contents/Resources/ffmpeg")
    }

    func test_fallsBackToHomebrewPath_whenBundlePathMissing() {
        let found = FFmpegLocator.locate(
            binaryName: "ffmpeg",
            bundleResourcePath: "/App/Contents/Resources",
            fallbackDirectories: ["/opt/homebrew/bin", "/usr/local/bin"],
            fileExists: { $0 == "/opt/homebrew/bin/ffmpeg" }
        )
        XCTAssertEqual(found, "/opt/homebrew/bin/ffmpeg")
    }

    func test_returnsNil_whenNothingExists() {
        let found = FFmpegLocator.locate(
            binaryName: "ffmpeg",
            bundleResourcePath: "/App/Contents/Resources",
            fallbackDirectories: ["/opt/homebrew/bin", "/usr/local/bin"],
            fileExists: { _ in false }
        )
        XCTAssertNil(found)
    }

    func test_handlesNilBundleResourcePath() {
        let found = FFmpegLocator.locate(
            binaryName: "ffmpeg",
            bundleResourcePath: nil,
            fallbackDirectories: ["/opt/homebrew/bin"],
            fileExists: { $0 == "/opt/homebrew/bin/ffmpeg" }
        )
        XCTAssertEqual(found, "/opt/homebrew/bin/ffmpeg")
    }
}
