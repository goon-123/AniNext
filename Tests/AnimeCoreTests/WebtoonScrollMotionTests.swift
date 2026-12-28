import XCTest
@testable import AnimeCore

final class WebtoonScrollMotionTests: XCTestCase {
    func testZoomingOutKeepsTheMiddleAndStaysInsideTheChapter() {
        // In the middle of a chapter, what was in the middle stays there.
        XCTAssertEqual(WebtoonZoom.restingTop(top: 5000, viewport: 900, scale: 2, height: 20_000), 4775)
        XCTAssertEqual(WebtoonZoom.restingTop(top: 5000, viewport: 900, scale: 3, height: 20_000), 4700)
        // At either end there is nothing further to show.
        XCTAssertEqual(WebtoonZoom.restingTop(top: 0, viewport: 900, scale: 2, height: 20_000), 0)
        XCTAssertEqual(WebtoonZoom.restingTop(top: 19_550, viewport: 900, scale: 2, height: 20_000), 19_100)
        // At the normal size nothing changes.
        XCTAssertEqual(WebtoonZoom.restingTop(top: 1234, viewport: 900, scale: 1, height: 20_000), 1234)
        XCTAssertEqual(WebtoonZoom.restingTop(top: 0, viewport: 900, scale: 2, height: 500), 0)
    }
    func testWhatIsKeptWhileZoomedCoversThePageBeforeDuringAndAfterZoomingOut() {
        let viewport = 900.0, height = 12_000.0
        for scale in stride(from: 1.0, through: 3.0, by: 0.25) {
            for top in stride(from: 0.0, through: height - viewport / scale, by: 37) {
                let resting = WebtoonZoom.restingTop(top: top, viewport: viewport, scale: scale, height: height)
                XCTAssertGreaterThanOrEqual(resting, 0); XCTAssertLessThanOrEqual(resting + viewport, height)
                // The zoomed part lies inside what the normal size shows.
                XCTAssertLessThanOrEqual(resting, top + 0.001)
                XCTAssertGreaterThanOrEqual(resting + viewport, top + viewport / scale - 0.001)
            }
        }
    }
    func testSlowMotionKeepsItsSpeedAcrossRefreshRatesAndPixelRounding() {
        for refreshRate in [20, 30, 60, 120] {
            for displayScale in [2.0, 3.0] {
                var motion = WebtoonScrollMotion(), displayed = 0.0
                for frame in 0...(refreshRate * 4) {
                    let target = motion.next(timestamp: Double(frame) / Double(refreshRate), offset: displayed, speed: 15, maximum: 5000)
                    displayed = (target * displayScale).rounded() / displayScale
                }
                XCTAssertEqual(displayed, 60, accuracy: 0.5 / displayScale)
            }
        }
    }
    func testSpeedChangesStopsAndExternalJumpsKeepTheCurrentPosition() {
        var motion = WebtoonScrollMotion()
        XCTAssertEqual(motion.next(timestamp: 1, offset: 100, speed: 15, maximum: 1000), 100)
        XCTAssertEqual(motion.next(timestamp: 1.2, offset: 100, speed: 15, maximum: 1000), 103, accuracy: 0.001)
        XCTAssertEqual(motion.next(timestamp: 1.4, offset: 103, speed: 120, maximum: 1000), 127, accuracy: 0.001)
        motion.reset()
        XCTAssertEqual(motion.next(timestamp: 50, offset: 127, speed: 120, maximum: 1000), 127)
        XCTAssertEqual(motion.next(timestamp: 50.2, offset: 600, speed: 120, maximum: 1000), 624, accuracy: 0.001)
        XCTAssertEqual(motion.next(timestamp: 50.4, offset: 990, speed: 120, maximum: 1000), 1000)
    }
    func testFastScrollingKeepsItsRateAndStopsAtChapterEnd() {
        for rate in [30, 60, 120] {
            var motion = WebtoonScrollMotion(), offset = 0.0
            for frame in 0...rate {
                offset = motion.next(timestamp: Double(frame) / Double(rate), offset: offset, speed: 1200, maximum: 5000)
            }
            XCTAssertEqual(offset, 1200, accuracy: 0.001)
            XCTAssertEqual(motion.next(timestamp: 2, offset: 4950, speed: 1200, maximum: 5000), 5000)
            motion.reset()
            XCTAssertEqual(motion.next(timestamp: 20, offset: 5000, speed: 1200, maximum: 5000), 5000)
        }
    }
}
