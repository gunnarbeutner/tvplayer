import XCTest
@testable import TVPlayer

final class BackgroundResumePolicyTests: XCTestCase {
    private let suspendedAt = Date(timeIntervalSince1970: 1_000_000)

    func testBriefBackgroundingResumesPlayback() {
        XCTAssertTrue(BackgroundResumePolicy.shouldResume(
            suspendedAt: suspendedAt,
            resumedAt: suspendedAt.addingTimeInterval(60)
        ))
    }

    func testBackgroundingForDaysDoesNotResumePlayback() {
        XCTAssertFalse(BackgroundResumePolicy.shouldResume(
            suspendedAt: suspendedAt,
            resumedAt: suspendedAt.addingTimeInterval(3 * 24 * 3_600)
        ))
    }

    func testClockMovingBackwardsDoesNotResumePlayback() {
        XCTAssertFalse(BackgroundResumePolicy.shouldResume(
            suspendedAt: suspendedAt,
            resumedAt: suspendedAt.addingTimeInterval(-3_600)
        ))
    }
}
