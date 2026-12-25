import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import TVPlayer
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

final class GuideGridLayoutTests: XCTestCase {
    func testChannelLogoCacheKeyDoesNotPersistCredentials() throws {
        let first = try XCTUnwrap(URL(string: "http://alice:secret@example.test:9981/imagecache/42?ticket=first&variant=dark"))
        let renewedTicket = try XCTUnwrap(URL(string: "http://bob:different@example.test:9981/imagecache/42?ticket=second&variant=dark"))

        let firstKey = ChannelLogoImageCache.cacheKey(for: first)
        let renewedKey = ChannelLogoImageCache.cacheKey(for: renewedTicket)

        XCTAssertEqual(firstKey, renewedKey)
        XCTAssertEqual(firstKey.count, 64)
        XCTAssertFalse(firstKey.contains("secret"))
        XCTAssertFalse(firstKey.contains("ticket"))
    }

    func testChannelLogoCacheKeySeparatesServersAndImageVariants() throws {
        let first = try XCTUnwrap(URL(string: "http://one.example.test/imagecache/42?variant=dark"))
        let otherServer = try XCTUnwrap(URL(string: "http://two.example.test/imagecache/42?variant=dark"))
        let otherVariant = try XCTUnwrap(URL(string: "http://one.example.test/imagecache/42?variant=light"))

        XCTAssertNotEqual(
            ChannelLogoImageCache.cacheKey(for: first),
            ChannelLogoImageCache.cacheKey(for: otherServer)
        )
        XCTAssertNotEqual(
            ChannelLogoImageCache.cacheKey(for: first),
            ChannelLogoImageCache.cacheKey(for: otherVariant)
        )
    }

    func testProgrammeArtworkIsDownsampledWithoutLogoAnalysis() throws {
        let cache = ChannelLogoImageCache(directoryURL: nil)
        let url = try XCTUnwrap(URL(string: "https://example.test/programme/42.jpg"))
        let data = try solidPNGData(width: 1_600, height: 900)

        let artwork = try XCTUnwrap(cache.store(
            data: data,
            for: url,
            kind: .programmeArtwork
        ))

        XCTAssertNil(artwork.backgroundTone)
        let image = try XCTUnwrap(cgImage(for: artwork.image))
        XCTAssertLessThanOrEqual(max(image.width, image.height), 1_280)
        XCTAssertNotNil(cache.memoryArtwork(for: url, kind: .programmeArtwork))
        XCTAssertNil(cache.memoryArtwork(for: url, kind: .channelLogo))
    }

    func testPersistedChannelLogoCanBeWarmedForTheFirstFrame() throws {
        let directoryURL = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: directoryURL) }

        let url = try XCTUnwrap(URL(string: "https://example.test/imagecache/42"))
        let data = try solidPNGData(width: 48, height: 48)
        let fileURL = directoryURL
            .appending(path: ChannelLogoImageCache.cacheKey(for: url))
            .appendingPathExtension("image")
        try data.write(to: fileURL)

        let cache = ChannelLogoImageCache(directoryURL: directoryURL)
        XCTAssertNil(cache.memoryArtwork(for: url))
        XCTAssertEqual(cache.warmMemoryFromDisk(for: [url]), 1)
        XCTAssertNotNil(cache.memoryArtwork(for: url))
    }

    func testPersistedProgrammeArtworkCanBeWarmedForTheFirstFrame() throws {
        let directoryURL = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: directoryURL) }

        let url = try XCTUnwrap(URL(string: "https://example.test/programme/42.jpg"))
        let data = try solidPNGData(width: 1_600, height: 900)
        let fileURL = directoryURL
            .appending(path: ChannelLogoImageCache.cacheKey(for: url))
            .appendingPathExtension("image")
        try data.write(to: fileURL)

        let cache = ChannelLogoImageCache(directoryURL: directoryURL)
        XCTAssertNil(cache.memoryArtwork(for: url, kind: .programmeArtwork))
        XCTAssertEqual(
            cache.warmMemoryFromDisk(for: [url], kind: .programmeArtwork),
            1
        )
        let artwork = try XCTUnwrap(cache.memoryArtwork(for: url, kind: .programmeArtwork))
        let image = try XCTUnwrap(cgImage(for: artwork.image))
        XCTAssertLessThanOrEqual(max(image.width, image.height), 1_280)
    }

    func testPlaybackFocusRestoresThePlayingChannelAndCurrentProgramme() throws {
        let now = Date(timeIntervalSince1970: 10_000)
        let firstChannel = channel(
            id: "first",
            programs: [program(id: "first-current", channelID: "first", around: now)]
        )
        let playingChannel = channel(
            id: "playing",
            programs: [program(id: "playing-current", channelID: "playing", around: now)]
        )
        let selection = PlaybackNavigationSelection(
            channelID: "playing",
            programID: "playing-current"
        )

        XCTAssertEqual(
            PlaybackFocusSelection.channelID(
                in: [firstChannel, playingChannel],
                selection: selection
            ),
            "playing"
        )
        XCTAssertEqual(
            PlaybackFocusSelection.programID(
                in: [firstChannel, playingChannel],
                selection: selection,
                at: now
            ),
            "playing-current"
        )
    }

    func testPlaybackFocusMovesToCurrentShowWhenOriginalShowHasEnded() throws {
        let now = Date(timeIntervalSince1970: 10_000)
        let ended = GuideProgram(
            id: "ended",
            channelID: "playing",
            title: "Ended",
            subtitle: nil,
            overview: "",
            start: now.addingTimeInterval(-3_600),
            end: now.addingTimeInterval(-1)
        )
        let current = program(id: "current", channelID: "playing", around: now)
        let selection = PlaybackNavigationSelection(channelID: "playing", programID: "ended")

        XCTAssertEqual(
            PlaybackFocusSelection.programID(
                in: [channel(id: "playing", programs: [ended, current])],
                selection: selection,
                at: now
            ),
            "current"
        )
    }

    func testPlaybackFocusIgnoresAChannelMissingFromTheGuide() throws {
        let selection = PlaybackNavigationSelection(channelID: "missing", programID: nil)

        XCTAssertNil(
            PlaybackFocusSelection.channelID(
                in: [channel(id: "available", programs: [])],
                selection: selection
            )
        )
    }

    func testInitialFocusSelectsCurrentProgrammeInsteadOfEarlierPlaceholder() throws {
        let now = Date(timeIntervalSince1970: 10_000)
        let earlier = GuideProgram(
            id: "earlier-channel-1",
            channelID: "channel-1",
            title: "Earlier programme",
            subtitle: nil,
            overview: "",
            start: now.addingTimeInterval(-3_600),
            end: now.addingTimeInterval(-1_800)
        )
        let current = GuideProgram(
            id: "current",
            channelID: "channel-1",
            title: "Current programme",
            subtitle: nil,
            overview: "",
            start: now.addingTimeInterval(-300),
            end: now.addingTimeInterval(1_500)
        )

        XCTAssertEqual(
            GuideFocusSelection.initialProgram(in: [earlier, current], at: now)?.id,
            "current"
        )
    }

    func testInitialFocusFallsBackToNextProgramme() throws {
        let now = Date(timeIntervalSince1970: 10_000)
        let earlier = GuideProgram(
            id: "earlier-channel-1",
            channelID: "channel-1",
            title: "Earlier programme",
            subtitle: nil,
            overview: "",
            start: now.addingTimeInterval(-3_600),
            end: now.addingTimeInterval(-1_800)
        )
        let next = GuideProgram(
            id: "next",
            channelID: "channel-1",
            title: "Next programme",
            subtitle: nil,
            overview: "",
            start: now.addingTimeInterval(600),
            end: now.addingTimeInterval(2_400)
        )

        XCTAssertEqual(
            GuideFocusSelection.initialProgram(in: [earlier, next], at: now)?.id,
            "next"
        )
    }

    func testForegroundFocusMovesFromAnEndedProgrammeToTheCurrentOneOnTheSameChannel() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func programme(_ id: String, _ channelID: String, _ start: TimeInterval, _ end: TimeInterval) -> GuideProgram {
            GuideProgram(
                id: id, channelID: channelID, title: id, subtitle: nil, overview: "",
                start: now.addingTimeInterval(start), end: now.addingTimeInterval(end)
            )
        }
        func channel(_ id: String, _ programs: [GuideProgram]) -> GuideChannel {
            GuideChannel(
                id: id, number: 1, name: id, monogram: "CH", tint: .blue,
                iconURL: nil, programs: programs
            )
        }
        let channels = [
            channel("one", [programme("one-now", "one", -300, 1_500)]),
            channel("two", [
                programme("two-days-ago", "two", -3 * 86_400, -3 * 86_400 + 1_800),
                programme("two-now", "two", -600, 1_200),
                programme("two-later", "two", 1_200, 3_000),
            ]),
        ]

        XCTAssertEqual(
            GuideFocusSelection.foregroundProgramID(
                focusedProgramID: "two-days-ago", in: channels, at: now
            ),
            "two-now"
        )
        XCTAssertEqual(
            GuideFocusSelection.foregroundProgramID(
                focusedProgramID: "two-later", in: channels, at: now
            ),
            "two-later"
        )
        XCTAssertNil(
            GuideFocusSelection.foregroundProgramID(
                focusedProgramID: "unknown", in: channels, at: now
            )
        )
    }

    func testInitialFocusDoesNotScrollBeforeTheGridHasStableBounds() throws {
        let firstRowFrame = CGRect(
            x: GuideGridMetrics.channelWidth + 100,
            y: GuideGridMetrics.headerHeight + GuideGridMetrics.rowInset,
            width: 180,
            height: GuideGridMetrics.cardHeight
        )
        let contentSize = CGSize(width: 2_000, height: 2_000)

        XCTAssertNil(GuideFocusScrollPosition.targetOffset(
            itemFrame: firstRowFrame,
            currentOffset: .zero,
            viewportSize: .zero,
            contentSize: contentSize
        ))
        XCTAssertNil(GuideFocusScrollPosition.targetOffset(
            itemFrame: firstRowFrame,
            currentOffset: .zero,
            viewportSize: CGSize(
                width: 1_920,
                height: GuideGridMetrics.headerHeight + GuideGridMetrics.rowHeight - 1
            ),
            contentSize: contentSize
        ))

        let stableOffset = try XCTUnwrap(GuideFocusScrollPosition.targetOffset(
            itemFrame: firstRowFrame,
            currentOffset: .zero,
            viewportSize: CGSize(width: 1_920, height: 600),
            contentSize: contentSize
        ))
        XCTAssertEqual(stableOffset.y, 0)
    }

    func testChannelFocusRevealScrollsReorderedHeaderIntoTheRealizedWindow() throws {
        let offset = try XCTUnwrap(GuideFocusScrollPosition.channelHeaderTargetOffset(
            section: 5,
            currentOffset: CGPoint(x: 720, y: 1_175),
            viewportSize: CGSize(width: 1_920, height: 600),
            contentSize: CGSize(width: 4_000, height: 2_000)
        ))

        XCTAssertEqual(offset.x, 720)
        XCTAssertEqual(offset.y, CGFloat(5) * GuideGridMetrics.rowHeight)
    }

    func testChannelFocusRevealKeepsVisibleHeaderStationary() throws {
        let currentOffset = CGPoint(x: 720, y: 300)
        let offset = try XCTUnwrap(GuideFocusScrollPosition.channelHeaderTargetOffset(
            section: 5,
            currentOffset: currentOffset,
            viewportSize: CGSize(width: 1_920, height: 600),
            contentSize: CGSize(width: 4_000, height: 2_000)
        ))

        XCTAssertEqual(offset, currentOffset)
    }

    func testInitialFocusPresentationUsesPendingTargetBeforeUIKitFocusArrives() {
        XCTAssertEqual(
            GuideFocusPresentation.selectionProgramID(
                requested: nil,
                pending: "favorite-current-show",
                preferred: "fallback-show"
            ),
            "favorite-current-show"
        )
        XCTAssertNil(GuideFocusPresentation.selectionProgramID(
            requested: "favorite-current-show",
            pending: nil,
            preferred: "fallback-show",
            isChannelFocusActive: true
        ))
        XCTAssertTrue(GuideFocusPresentation.showsPendingFocus(
            programID: "favorite-current-show",
            pendingProgramID: "favorite-current-show",
            currentlyFocusedProgramID: nil
        ))
        XCTAssertFalse(GuideFocusPresentation.showsPendingFocus(
            programID: "favorite-current-show",
            pendingProgramID: "favorite-current-show",
            currentlyFocusedProgramID: "previous-show"
        ))
        XCTAssertFalse(GuideFocusPresentation.presentsProgramFocus(
            isUIKitFocused: true,
            showsPendingFocus: false,
            isChannelFocusActive: true
        ))
        XCTAssertTrue(GuideFocusPresentation.allowsProgramFocus(
            programID: "favorite-current-show",
            pendingProgramID: "favorite-current-show",
            isGuideEnabled: true
        ))
        XCTAssertTrue(GuideFocusPresentation.allowsProgramFocus(
            programID: "favorite-current-show",
            pendingProgramID: nil,
            isGuideEnabled: true
        ))
        XCTAssertFalse(GuideFocusPresentation.shouldCommitChannelFocus(
            pendingProgramID: "favorite-current-show"
        ))
        XCTAssertTrue(GuideFocusPresentation.shouldCommitChannelFocus(
            pendingProgramID: nil
        ))
        XCTAssertFalse(GuideFocusPresentation.shouldCommitProgramFocus(
            channelSnapshotRestoreID: "favorite-channel"
        ))
        XCTAssertTrue(GuideFocusPresentation.shouldCommitProgramFocus(
            channelSnapshotRestoreID: nil
        ))
    }

    func testSnapshotFocusFallsBackToPreferredProgrammeWhenRetainedProgrammeExpired() {
        let availableProgramIDs: Set<GuideProgram.ID> = ["current-programme"]

        XCTAssertEqual(
            GuideFocusPresentation.snapshotFocusTarget(
                requested: "yesterdays-programme",
                preferred: "current-programme",
                isAvailable: availableProgramIDs.contains
            ),
            "current-programme"
        )
        XCTAssertEqual(
            GuideFocusPresentation.snapshotFocusTarget(
                requested: "retained-programme",
                preferred: "current-programme",
                isAvailable: { $0 == "retained-programme" }
            ),
            "retained-programme"
        )
    }

    func testProgramMarkerPresentationTruthTable() {
        for isUIKitFocused in [false, true] {
            for showsPendingFocus in [false, true] {
                for isChannelFocusActive in [false, true] {
                    XCTAssertEqual(
                        GuideFocusPresentation.presentsProgramFocus(
                            isUIKitFocused: isUIKitFocused,
                            showsPendingFocus: showsPendingFocus,
                            isChannelFocusActive: isChannelFocusActive
                        ),
                        !isChannelFocusActive
                            && (isUIKitFocused || showsPendingFocus),
                        "Unexpected presentation for UIKit=\(isUIKitFocused), "
                            + "pending=\(showsPendingFocus), "
                            + "channel=\(isChannelFocusActive)"
                    )
                }
            }
        }
    }

    func testProgramFocusEligibilityTruthTable() {
        for isGuideEnabled in [false, true] {
            for pendingProgramID: GuideProgram.ID? in [nil, "target"] {
                for programID in ["target", "other"] {
                    let expected = isGuideEnabled
                        && (pendingProgramID == nil || pendingProgramID == programID)
                    XCTAssertEqual(
                        GuideFocusPresentation.allowsProgramFocus(
                            programID: programID,
                            pendingProgramID: pendingProgramID,
                            isGuideEnabled: isGuideEnabled
                        ),
                        expected,
                        "Unexpected eligibility for enabled=\(isGuideEnabled), "
                            + "pending=\(String(describing: pendingProgramID)), "
                            + "program=\(programID)"
                    )
                }
            }
        }
    }

    func testPendingAndConfirmedFocusCommitPoliciesAreMutuallyExclusive() {
        XCTAssertTrue(GuideFocusPresentation.shouldCommitChannelFocus(
            pendingProgramID: nil
        ))
        XCTAssertFalse(GuideFocusPresentation.shouldCommitChannelFocus(
            pendingProgramID: "outgoing-program"
        ))
        XCTAssertTrue(GuideFocusPresentation.shouldCommitProgramFocus(
            channelSnapshotRestoreID: nil
        ))
        XCTAssertFalse(GuideFocusPresentation.shouldCommitProgramFocus(
            channelSnapshotRestoreID: "restoring-channel"
        ))
    }

    func testProgramFocusRestoreNeverOverridesChannelFocus() {
        for isRestoreRequest in [false, true] {
            for hasChannelFocus in [false, true] {
                XCTAssertEqual(
                    GuideFocusPresentation.programFocusRestoreTarget(
                        programID: "selected-program",
                        isRestoreRequest: isRestoreRequest,
                        hasChannelFocus: hasChannelFocus
                    ),
                    isRestoreRequest && !hasChannelFocus
                        ? "selected-program"
                        : nil
                )
            }
        }
        XCTAssertNil(GuideFocusPresentation.programFocusRestoreTarget(
            programID: nil,
            isRestoreRequest: true,
            hasChannelFocus: false
        ))
    }

    func testDirectionalInputUsesItsEventCellDuringFocusTransitions() {
        XCTAssertEqual(
            GuideFocusNavigation.inputOrigin(
                confirmedProgramID: "stale-row",
                pendingProgramID: "pending-row",
                eventProgramID: "row-1"
            ),
            "row-1"
        )
        XCTAssertEqual(
            GuideFocusNavigation.inputOrigin(
                confirmedProgramID: nil,
                pendingProgramID: "row-2",
                eventProgramID: "row-1"
            ),
            "row-1"
        )
    }

    func testNativeFocusUsesExplicitHandoffWhenAnEmptyGuideRowIsSkipped() {
        let now = Date(timeIntervalSince1970: 10_000)
        let snapshot = GuideGridSnapshot(
            channels: [
                channel(id: "first", programs: [
                    program(id: "first-current", channelID: "first", around: now)
                ]),
                channel(id: "empty", programs: []),
                channel(id: "third", programs: [
                    program(id: "third-current", channelID: "third", around: now)
                ]),
            ],
            timeline: timeline(around: now),
            revision: 1
        )

        XCTAssertEqual(
            snapshot.nativeFocusResolution(
                from: "first-current",
                to: "third-current",
                nativeCandidateProgramID: "third-current"
            ),
            .requestExplicitly("third-current")
        )
    }

    func testNativeFocusKeepsAdjacentGuideMovementNative() {
        let now = Date(timeIntervalSince1970: 10_000)
        let snapshot = GuideGridSnapshot(
            channels: [
                channel(id: "first", programs: [
                    program(id: "first-current", channelID: "first", around: now)
                ]),
                channel(id: "second", programs: [
                    program(id: "second-current", channelID: "second", around: now)
                ]),
            ],
            timeline: timeline(around: now),
            revision: 1
        )

        XCTAssertEqual(
            snapshot.nativeFocusResolution(
                from: "first-current",
                to: "second-current",
                nativeCandidateProgramID: "second-current"
            ),
            .acceptNative
        )
    }

    func testNativeFocusLeavesUnavailableGuidePlaceholderExplicitlyInBothDirections() throws {
        let now = Date(timeIntervalSince1970: 10_000)
        let guideTimeline = timeline(around: now)
        let unavailableProgram = try XCTUnwrap(
            TVHeadendClient.programsFillingPastGap(
                [],
                channelID: "middle",
                timeline: guideTimeline,
                now: now
            ).first
        )
        let snapshot = GuideGridSnapshot(
            channels: [
                channel(id: "first", programs: [
                    program(id: "first-current", channelID: "first", around: now)
                ]),
                channel(id: "middle", programs: [
                    unavailableProgram
                ]),
                channel(id: "third", programs: [
                    program(id: "third-current", channelID: "third", around: now)
                ]),
            ],
            timeline: guideTimeline,
            revision: 1
        )

        XCTAssertEqual(
            snapshot.nativeFocusResolution(
                from: unavailableProgram.id,
                to: "first-current",
                nativeCandidateProgramID: "first-current"
            ),
            .requestExplicitly("first-current")
        )
        XCTAssertEqual(
            snapshot.nativeFocusResolution(
                from: unavailableProgram.id,
                to: "third-current",
                nativeCandidateProgramID: "third-current"
            ),
            .requestExplicitly("third-current")
        )
        XCTAssertEqual(
            snapshot.nativeFocusResolution(
                from: "first-current",
                to: unavailableProgram.id,
                nativeCandidateProgramID: unavailableProgram.id
            ),
            .acceptNative
        )
    }

    /// tvOS takes noticeably longer to move focus onto a view that is several
    /// screens wide, so a long programme is laid out as the part in view.
    func testProgrammeLongerThanTheScreenIsLaidOutAsItsVisiblePart() {
        let viewport = CGSize(width: 1_920, height: 1_000)
        let eightHours = CGRect(
            x: GuideGridMetrics.channelWidth,
            y: 63,
            width: 8 * GuideTimeline.pointsPerHour,
            height: GuideGridMetrics.cardHeight
        )

        for offsetX: CGFloat in [0, 400, 1_100, eightHours.maxX - viewport.width] {
            let frame = GuideProgramPresentation.cellFrame(
                itemFrame: eightHours,
                isUnavailablePlaceholder: false,
                contentOffset: CGPoint(x: offsetX, y: 0),
                viewportSize: viewport
            )
            let screen = CGRect(origin: CGPoint(x: offsetX, y: 0), size: viewport)

            XCTAssertTrue(
                frame.contains(eightHours.intersection(screen)),
                "The part on screen at offset \(offsetX) must stay covered."
            )
            XCTAssertTrue(eightHours.contains(frame))
            XCTAssertLessThan(frame.width, viewport.width * 1.1, "offset \(offsetX)")
        }
    }

    func testProgrammeThatFitsTheScreenKeepsItsFrame() {
        let twoHours = CGRect(
            x: 900,
            y: 63,
            width: 2 * GuideTimeline.pointsPerHour,
            height: GuideGridMetrics.cardHeight
        )

        let frame = GuideProgramPresentation.cellFrame(
            itemFrame: twoHours,
            isUnavailablePlaceholder: false,
            contentOffset: CGPoint(x: 1_200, y: 0),
            viewportSize: CGSize(width: 1_920, height: 1_000)
        )

        XCTAssertEqual(frame, twoHours)
    }

    func testMovingDownSelectsCurrentProgrammeOnNextChannel() throws {
        let now = Date(timeIntervalSince1970: 10_000)
        let first = channel(
            id: "first",
            programs: [
                GuideProgram(
                    id: "long-current",
                    channelID: "first",
                    title: "Long current",
                    subtitle: nil,
                    overview: "",
                    start: now.addingTimeInterval(-7_200),
                    end: now.addingTimeInterval(7_200)
                )
            ]
        )
        let second = channel(
            id: "second",
            programs: [
                GuideProgram(
                    id: "second-current",
                    channelID: "second",
                    title: "Current",
                    subtitle: nil,
                    overview: "",
                    start: now.addingTimeInterval(-1_800),
                    end: now.addingTimeInterval(1_800)
                ),
                GuideProgram(
                    id: "second-next",
                    channelID: "second",
                    title: "Next",
                    subtitle: nil,
                    overview: "",
                    start: now.addingTimeInterval(1_800),
                    end: now.addingTimeInterval(5_400)
                )
            ]
        )
        let snapshot = GuideGridSnapshot(
            channels: [first, second],
            timeline: timeline(around: now),
            revision: 1
        )

        XCTAssertEqual(
            snapshot.destinationProgramID(
                from: "long-current",
                direction: .down,
                at: now
            ),
            "second-current"
        )
    }

    func testMovingDownNeverWrapsFromLastChannelToFirst() throws {
        let now = Date(timeIntervalSince1970: 10_000)
        let first = channel(
            id: "first",
            programs: [program(id: "first-current", channelID: "first", around: now)]
        )
        let last = channel(
            id: "last",
            programs: [program(id: "last-current", channelID: "last", around: now)]
        )
        let snapshot = GuideGridSnapshot(
            channels: [first, last],
            timeline: timeline(around: now),
            revision: 1
        )

        XCTAssertNil(
            snapshot.destinationProgramID(
                from: "last-current",
                direction: .down,
                at: now
            )
        )
    }

    func testVerticalNavigationPreservesFutureProgrammeTime() throws {
        let now = Date(timeIntervalSince1970: 10_000)
        let selected = GuideProgram(
            id: "selected",
            channelID: "first",
            title: "Selected",
            subtitle: nil,
            overview: "",
            start: now.addingTimeInterval(3_600),
            end: now.addingTimeInterval(7_200)
        )
        let overlapping = GuideProgram(
            id: "overlapping",
            channelID: "second",
            title: "Overlapping",
            subtitle: nil,
            overview: "",
            start: now.addingTimeInterval(4_500),
            end: now.addingTimeInterval(8_100)
        )
        let snapshot = GuideGridSnapshot(
            channels: [
                channel(id: "first", programs: [selected]),
                channel(id: "second", programs: [overlapping]),
            ],
            timeline: timeline(around: now),
            revision: 1
        )

        XCTAssertEqual(
            snapshot.destinationProgramID(
                from: selected.id,
                direction: .down,
                at: now
            ),
            overlapping.id
        )
    }

    func testMovingUpSkipsIntermediateChannelWithoutVisibleProgramme() throws {
        let now = Date(timeIntervalSince1970: 10_000)
        let first = channel(
            id: "first",
            programs: [program(id: "first-current", channelID: "first", around: now)]
        )
        let empty = channel(id: "empty", programs: [])
        let third = channel(
            id: "third",
            programs: [program(id: "third-current", channelID: "third", around: now)]
        )
        let snapshot = GuideGridSnapshot(
            channels: [first, empty, third],
            timeline: timeline(around: now),
            revision: 1
        )

        XCTAssertEqual(
            snapshot.destinationProgramID(
                from: "third-current",
                direction: .up,
                at: now
            ),
            "first-current"
        )
    }

    func testOnlyFirstChannelMayExitGuideUpward() {
        let now = Date(timeIntervalSince1970: 10_000)
        let first = channel(
            id: "first",
            programs: [program(id: "first-current", channelID: "first", around: now)]
        )
        let second = channel(
            id: "second",
            programs: [program(id: "second-current", channelID: "second", around: now)]
        )
        let snapshot = GuideGridSnapshot(
            channels: [first, second],
            timeline: timeline(around: now),
            revision: 1
        )

        XCTAssertTrue(
            snapshot.isAtBoundary(
                programID: "first-current",
                direction: .up
            )
        )
        XCTAssertFalse(
            snapshot.isAtBoundary(
                programID: "second-current",
                direction: .up
            )
        )
    }

    func testCollectionSnapshotIndexesProgrammeGeometry() throws {
        let now = Date(timeIntervalSince1970: 10_000)
        let timeline = timeline(around: now)
        let first = program(id: "first", channelID: "one", around: now)
        let second = GuideProgram(
            id: "second",
            channelID: "two",
            title: "Second",
            subtitle: nil,
            overview: "",
            start: now.addingTimeInterval(1_800),
            end: now.addingTimeInterval(3_600)
        )
        let snapshot = GuideGridSnapshot(
            channels: [
                channel(id: "one", programs: [first]),
                channel(id: "two", programs: [second]),
            ],
            timeline: timeline,
            revision: 7
        )

        XCTAssertEqual(snapshot.revision, 7)
        XCTAssertEqual(snapshot.indexPath(for: first.id), IndexPath(item: 0, section: 0))
        XCTAssertEqual(snapshot.indexPath(for: second.id), IndexPath(item: 0, section: 1))
        let secondItem = try XCTUnwrap(snapshot.item(at: IndexPath(item: 0, section: 1)))
        XCTAssertEqual(
            secondItem.frame.minY,
            GuideGridMetrics.headerHeight + GuideGridMetrics.rowHeight + GuideGridMetrics.rowInset
        )
        XCTAssertEqual(
            snapshot.contentSize.height,
            GuideGridMetrics.headerHeight + 2 * GuideGridMetrics.rowHeight
        )
    }

    func testNowIndicatorUsesTheSharedTimelineCoordinate() throws {
        let start = Date(timeIntervalSince1970: 10_000)
        let timeline = GuideTimeline(
            start: start,
            end: start.addingTimeInterval(3_600)
        )
        let now = start.addingTimeInterval(1_800)

        XCTAssertEqual(
            try XCTUnwrap(GuideGridMetrics.nowIndicatorX(in: timeline, at: now)),
            timeline.xOffset(for: now),
            accuracy: 0.001
        )
        XCTAssertNil(
            GuideGridMetrics.nowIndicatorX(
                in: timeline,
                at: start.addingTimeInterval(-1)
            )
        )
        XCTAssertNil(
            GuideGridMetrics.nowIndicatorX(
                in: timeline,
                at: timeline.end.addingTimeInterval(1)
            )
        )
    }

    func testCollectionSnapshotQueriesOnlyIntersectingProgrammes() {
        let start = Date(timeIntervalSince1970: 0)
        let timeline = GuideTimeline(
            start: start,
            end: start.addingTimeInterval(6 * 3_600)
        )
        let programs = (0..<6).map { index in
            GuideProgram(
                id: "program-\(index)",
                channelID: "channel",
                title: "Program \(index)",
                subtitle: nil,
                overview: "",
                start: start.addingTimeInterval(Double(index) * 3_600),
                end: start.addingTimeInterval(Double(index + 1) * 3_600)
            )
        }
        let snapshot = GuideGridSnapshot(
            channels: [channel(id: "channel", programs: programs)],
            timeline: timeline,
            revision: 1
        )
        let secondHourStart = GuideGridMetrics.channelWidth + GuideTimeline.pointsPerHour
        let visible = snapshot.items(
            inRow: 0,
            intersecting: secondHourStart...(secondHourStart + GuideTimeline.pointsPerHour - 10)
        )

        XCTAssertEqual(visible.map(\.id), ["program-1"])
    }

    func testCollectionSnapshotRendersOnlyViewportProgrammesWhileRetainingFocus() {
        let start = Date(timeIntervalSince1970: 0)
        let timeline = GuideTimeline(
            start: start,
            end: start.addingTimeInterval(6 * 3_600)
        )
        let programs = (0..<6).map { index in
            GuideProgram(
                id: "program-\(index)",
                channelID: "channel",
                title: "Program \(index)",
                subtitle: nil,
                overview: "",
                start: start.addingTimeInterval(Double(index) * 3_600),
                end: start.addingTimeInterval(Double(index + 1) * 3_600)
            )
        }
        let snapshot = GuideGridSnapshot(
            channels: [channel(id: "channel", programs: programs)],
            timeline: timeline,
            revision: 1
        )
        let secondHourStart = GuideGridMetrics.channelWidth + GuideTimeline.pointsPerHour
        let rendered = snapshot.renderedItems(
            inRow: 0,
            intersecting: secondHourStart...(secondHourStart + GuideTimeline.pointsPerHour - 10),
            retaining: "program-4"
        )

        XCTAssertEqual(rendered.map(\.id), ["program-1", "program-4"])
    }

    func testHorizontalRenderWindowIsStableWithinQuarterViewportBucket() {
        let viewportWidth: CGFloat = 1_000
        let contentWidth: CGFloat = 10_000
        let first = GuideGridRenderWindow.horizontalRange(
            contentOffsetX: 1,
            viewportWidth: viewportWidth,
            contentWidth: contentWidth
        )
        let sameBucket = GuideGridRenderWindow.horizontalRange(
            contentOffsetX: 249,
            viewportWidth: viewportWidth,
            contentWidth: contentWidth
        )
        let nextBucket = GuideGridRenderWindow.horizontalRange(
            contentOffsetX: 250,
            viewportWidth: viewportWidth,
            contentWidth: contentWidth
        )

        XCTAssertEqual(first, sameBucket)
        XCTAssertNotEqual(first, nextBucket)
        XCTAssertTrue(
            nextBucket.contains(250 + GuideGridMetrics.channelWidth)
        )
        XCTAssertTrue(nextBucket.contains(250 + viewportWidth))
    }

    func testCollectionSnapshotUsesIndexedVerticalNavigation() {
        let now = Date(timeIntervalSince1970: 10_000)
        let snapshot = GuideGridSnapshot(
            channels: [
                channel(id: "first", programs: [
                    program(id: "first-current", channelID: "first", around: now)
                ]),
                channel(id: "empty", programs: []),
                channel(id: "third", programs: [
                    program(id: "third-current", channelID: "third", around: now)
                ]),
            ],
            timeline: timeline(around: now),
            revision: 1
        )

        XCTAssertEqual(
            snapshot.destinationProgramID(
                from: "first-current",
                direction: .down,
                at: now
            ),
            "third-current"
        )
        XCTAssertTrue(snapshot.isAtBoundary(programID: "first-current", direction: .up))
    }

    func testCollectionSnapshotUsesIndexedHorizontalNavigation() {
        let start = Date(timeIntervalSince1970: 10_000)
        let programmes = (0..<3).map { index in
            GuideProgram(
                id: "program-\(index)",
                channelID: "channel",
                title: "Program \(index)",
                subtitle: nil,
                overview: "",
                start: start.addingTimeInterval(Double(index) * 1_800),
                end: start.addingTimeInterval(Double(index + 1) * 1_800)
            )
        }
        let snapshot = GuideGridSnapshot(
            channels: [channel(id: "channel", programs: programmes)],
            timeline: GuideTimeline(
                start: start,
                end: start.addingTimeInterval(5_400)
            ),
            revision: 1
        )

        XCTAssertEqual(
            snapshot.destinationProgramID(
                from: "program-1",
                direction: .left,
                at: start
            ),
            "program-0"
        )
        XCTAssertEqual(
            snapshot.destinationProgramID(
                from: "program-1",
                direction: .right,
                at: start
            ),
            "program-2"
        )
        XCTAssertNil(
            snapshot.destinationProgramID(
                from: "program-0",
                direction: .left,
                at: start
            )
        )
        XCTAssertNil(
            snapshot.destinationProgramID(
                from: "program-2",
                direction: .right,
                at: start
            )
        )
    }

    func testCollectionSnapshotHandlesStressSizedGuide() {
        let start = Date(timeIntervalSince1970: 100_000)
        let timeline = GuideTimeline(
            start: start,
            end: start.addingTimeInterval(8 * 3_600)
        )
        let channels = (0..<500).map { channelIndex in
            let programs = (0..<16).map { programIndex in
                GuideProgram(
                    id: "\(channelIndex)-\(programIndex)",
                    channelID: "channel-\(channelIndex)",
                    title: "Programme \(programIndex)",
                    subtitle: nil,
                    overview: "",
                    start: start.addingTimeInterval(Double(programIndex) * 1_800),
                    end: start.addingTimeInterval(Double(programIndex + 1) * 1_800)
                )
            }
            return channel(id: "channel-\(channelIndex)", programs: programs)
        }

        let snapshot = GuideGridSnapshot(
            channels: channels,
            timeline: timeline,
            revision: 1
        )

        XCTAssertEqual(snapshot.rows.count, 500)
        XCTAssertEqual(snapshot.locationByProgramID.count, 8_000)
        XCTAssertEqual(snapshot.rows[499].count, 16)
        XCTAssertEqual(
            snapshot.indexPath(for: "499-15"),
            IndexPath(item: 15, section: 499)
        )
    }

#if canImport(UIKit)
    /// A guide reload reconfigures the timeline header while the grid is
    /// scrolled. Its labels must still line up with the timeline afterwards.
    @MainActor
    func testTimelineHeaderStaysAlignedWhenReconfiguredWhileScrolled() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let staleTimeline = timeline(around: now)
        let refreshedTimeline = timeline(around: now.addingTimeInterval(10_800))
        let header = GuideTimelineHeaderReusableView(
            frame: CGRect(x: 0, y: 0, width: 1_640, height: GuideGridMetrics.headerHeight)
        )

        func scroll(to offset: CGFloat) {
            let attributes = GuideTimelineLayoutAttributes(
                forSupplementaryViewOfKind: GuideCollectionElementKind.timelineHeader,
                with: IndexPath(item: 0, section: 0)
            )
            attributes.frame = header.frame
            attributes.horizontalOffset = offset
            header.apply(attributes)
        }

        header.configure(snapshot: GuideGridSnapshot(
            channels: [], timeline: staleTimeline, revision: 1
        ))
        scroll(to: 1_072)
        let refreshed = GuideGridSnapshot(
            channels: [], timeline: refreshedTimeline, revision: 2
        )
        header.configure(snapshot: refreshed)
        scroll(to: 2_250)

        for mark in refreshed.marks.prefix(12) {
            let label = try XCTUnwrap(
                header.allSubviews.compactMap { $0 as? UILabel }
                    .first { $0.text == mark.title }
            )
            XCTAssertEqual(
                label.convert(label.bounds, to: header).minX,
                mark.x + GuideGridMetrics.timelineMarkLeadingInset - 2_250,
                accuracy: 0.5,
                "Header label \(mark.title) is misaligned with the timeline"
            )
        }
    }
#endif

    private func channel(id: String, programs: [GuideProgram]) -> GuideChannel {
        GuideChannel(
            id: id,
            number: 1,
            name: id,
            monogram: String(id.prefix(2)).uppercased(),
            tint: .orange,
            iconURL: nil,
            programs: programs
        )
    }

    private func program(id: String, channelID: String, around date: Date) -> GuideProgram {
        GuideProgram(
            id: id,
            channelID: channelID,
            title: id,
            subtitle: nil,
            overview: "",
            start: date.addingTimeInterval(-300),
            end: date.addingTimeInterval(1_500)
        )
    }

    private func timeline(around date: Date) -> GuideTimeline {
        GuideTimeline(
            start: date.addingTimeInterval(-10_800),
            end: date.addingTimeInterval(10_800)
        )
    }
}

private func solidPNGData(width: Int, height: Int) throws -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    let context = try XCTUnwrap(CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ))
    context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))

    let image = try XCTUnwrap(context.makeImage())
    let data = NSMutableData()
    let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
        data,
        UTType.png.identifier as CFString,
        1,
        nil
    ))
    CGImageDestinationAddImage(destination, image, nil)
    XCTAssertTrue(CGImageDestinationFinalize(destination))
    return data as Data
}

private func cgImage(for image: PlatformImage) -> CGImage? {
#if canImport(UIKit)
    image.cgImage
#else
    var proposedRect = CGRect(origin: .zero, size: image.size)
    return image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil)
#endif
}

#if canImport(UIKit)
private extension UIView {
    var allSubviews: [UIView] {
        subviews + subviews.flatMap(\.allSubviews)
    }
}
#endif
