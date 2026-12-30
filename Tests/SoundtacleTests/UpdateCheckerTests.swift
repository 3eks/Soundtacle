import XCTest
@testable import Soundtacle

final class UpdateCheckerTests: XCTestCase {
    func testReleaseVersionsCompareByNumber() throws {
        XCTAssertLessThan(try XCTUnwrap(ReleaseVersion("0.9.1")), try XCTUnwrap(ReleaseVersion("v0.10")))
        XCTAssertEqual(ReleaseVersion("v1.0"), ReleaseVersion("1.0.0"))
        for text in ["", "development", "1.2.3.4", "1..2", "1.-2", "1.0-beta"] { XCTAssertNil(ReleaseVersion(text), text) }
    }

    @MainActor
    func testOnlyANewerReleaseOnGitHubIsOffered() throws {
        let page = try XCTUnwrap(URL(string: "https://github.com/3eks/Soundtacle/releases/tag/v0.2.0"))
        let release = UpdateChecker.Release(tag_name: "v0.2.0", html_url: page)
        XCTAssertEqual(UpdateChecker.evaluate(release, current: "0.1.0"), .available(version: "0.2.0", page: page))
        XCTAssertEqual(UpdateChecker.evaluate(release, current: "0.2.0"), .upToDate)
        let elsewhere = UpdateChecker.Release(tag_name: "v0.2.0", html_url: try XCTUnwrap(URL(string: "https://example.com")))
        XCTAssertEqual(UpdateChecker.evaluate(elsewhere, current: "0.1.0"), .failed)
    }
}
