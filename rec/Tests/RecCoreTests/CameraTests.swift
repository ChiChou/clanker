import CoreGraphics
import Foundation
import Testing
@testable import RecCore

@Test func easingsRunFromZeroToOne() {
    for easing in Easing.allCases {
        #expect(abs(easing.apply(0)) < 1e-9)
        #expect(abs(easing.apply(1) - 1) < 1e-9)
        #expect(easing.apply(0.25) < easing.apply(0.75))
    }
}

@Test func cameraIsStillOutsideSegments() {
    let project = EditProject(segments: [ZoomSegment(start: 2, end: 5)])
    #expect(Camera.state(at: 1, project: project) { _ in nil } == .identity)
    #expect(Camera.state(at: 6, project: project) { _ in nil } == .identity)
}

@Test func cameraZoomsFullyBetweenRamps() {
    let segment = ZoomSegment(start: 2, end: 6, scale: 2, focus: .point(x: 0.5, y: 0.5), ramp: 0.5)
    let state = Camera.state(at: 4, project: EditProject(segments: [segment])) { _ in nil }
    #expect(state.scale == 2)
    #expect(state.center == CGPoint(x: 0.5, y: 0.5))
}

@Test func cameraEasesInHalfway() {
    let segment = ZoomSegment(start: 0, end: 10, scale: 3, ramp: 1, easing: .smooth)
    let state = Camera.state(at: 0.5, project: EditProject(segments: [segment])) { _ in CGPoint(x: 0.5, y: 0.5) }
    #expect(abs(state.scale - 2) < 1e-9)
}

@Test func cameraKeepsTheViewInsideTheFrame() {
    let segment = ZoomSegment(start: 0, end: 10, scale: 2, focus: .point(x: 0.95, y: 0.02))
    let state = Camera.state(at: 5, project: EditProject(segments: [segment])) { _ in nil }
    #expect(state.center == CGPoint(x: 0.75, y: 0.25))
    #expect(state.visibleOrigin == CGPoint(x: 0.5, y: 0))
}

@Test func shortSegmentsShareTheirLengthBetweenRamps() {
    let segment = ZoomSegment(start: 0, end: 0.6, ramp: 1)
    #expect(segment.effectiveRamp == 0.3)
    #expect(abs(segment.weight(at: 0.3) - 1) < 1e-9)
}

@Test func autoSegmentsGroupBurstsOfClicks() {
    let clicks = [1.0, 1.8, 2.5, 9.0].map { MouseClick(t: $0, x: 0.5, y: 0.5) }
    let segments = Camera.autoSegments(clicks: clicks, duration: 12)
    #expect(segments.count == 2)
    #expect(abs(segments[0].start - 0.3) < 1e-9)
    #expect(abs(segments[0].end - 4.0) < 1e-9)
    #expect(abs(segments[1].start - 8.3) < 1e-9)
}

@Test func autoSegmentsMergeWhenTheyWouldOverlap() {
    // 2.1 s apart: separate bursts, but the first holds until 2.5 and the second leads in from 2.4.
    let clicks = [1.0, 3.1].map { MouseClick(t: $0, x: 0.5, y: 0.5) }
    #expect(Camera.autoSegments(clicks: clicks, duration: 10).count == 1)
}

@Test func trackInterpolatesBetweenSamples() {
    let track = MouseTrack(regionSize: CGSize(width: 100, height: 100), samples: [
        MouseSample(t: 0, x: 0, y: 0),
        MouseSample(t: 1, x: 1, y: 0.5),
    ])
    #expect(track.position(at: 0.5) == CGPoint(x: 0.5, y: 0.25))
    #expect(track.position(at: 5) == CGPoint(x: 1, y: 0.5))
}

@Test func smoothingLagsBehindAJump() {
    let samples = (0...60).map { i in MouseSample(t: Double(i) / 60, x: i < 30 ? 0 : 1, y: 0) }
    let smooth = MouseTrack(regionSize: CGSize(width: 1, height: 1), samples: samples).smoothed(timeConstant: 0.1)
    let justAfter = smooth.position(at: 0.52)!.x
    #expect(justAfter > 0 && justAfter < 0.5)
    #expect(smooth.position(at: 1)!.x > 0.9)
}

@Test func cursorOutsideTheAreaHoldsTheLastPositionInside() {
    let track = MouseTrack(regionSize: CGSize(width: 1, height: 1), samples: [
        MouseSample(t: 0, x: 1.2, y: 0.5),
        MouseSample(t: 1, x: 0.3, y: 0.4),
        MouseSample(t: 2, x: 0.4, y: 1.03),
        MouseSample(t: 3, x: 0.6, y: 0.6),
    ]).holdingInside()
    #expect(track.samples.map { CGPoint(x: $0.x, y: $0.y) } == [
        CGPoint(x: 0.3, y: 0.4), CGPoint(x: 0.3, y: 0.4), CGPoint(x: 0.3, y: 0.4), CGPoint(x: 0.6, y: 0.6),
    ])
}

@Test func autoSegmentsSkipClicksOutsideTheVideo() {
    let clicks = [MouseClick(t: 1, x: 0.5, y: 1.03), MouseClick(t: 8, x: 0.5, y: 0.5)]
    let segments = Camera.autoSegments(clicks: clicks, duration: 12)
    #expect(segments.count == 1)
    #expect(abs(segments[0].start - 7.3) < 1e-9)
}

@Test func fillingCropsToTheOutputShapeAtTheAnchor() {
    let source = CGSize(width: 3600, height: 2260)
    let top = Framing(mode: .fill, anchor: CGPoint(x: 0.5, y: 0)).baseRect(source: source, outputAspect: 16.0 / 9.0)
    #expect(top == CGRect(x: 0, y: 0, width: 3600, height: 2025))
    let bottom = Framing(mode: .fill, anchor: CGPoint(x: 0.5, y: 1)).baseRect(source: source, outputAspect: 16.0 / 9.0)
    #expect(bottom.minY == 235)
    let vertical = Framing(mode: .fill, anchor: CGPoint(x: 0, y: 0)).baseRect(source: source, outputAspect: 9.0 / 16.0)
    #expect(vertical.minX == 0 && abs(vertical.width - 1271.25) < 0.01)
}

@Test func fittingLetterboxesIntoTheOutput() {
    let framing = Framing(mode: .fit)
    let source = CGSize(width: 1000, height: 1000)
    #expect(framing.baseRect(source: source, outputAspect: 16.0 / 9.0) == CGRect(origin: .zero, size: source))
    #expect(framing.destinationRect(base: source, output: CGSize(width: 1920, height: 1080))
        == CGRect(x: 420, y: 0, width: 1080, height: 1080))
}

@Test func projectRoundTripsThroughJSON() throws {
    let project = RecProject(appName: "Ceviche", created: Date(timeIntervalSince1970: 0),
                             regionSize: CGSize(width: 1800, height: 1130), outputPresetID: "twitter",
                             edits: EditProject(segments: [ZoomSegment(start: 1, end: 3, focus: .point(x: 0.2, y: 0.3))]))
    let decoded = try JSONDecoder().decode(RecProject.self, from: JSONEncoder().encode(project))
    #expect(decoded == project)
    #expect(decoded.outputPreset == .twitter)
}

@Test func zoomsPanPastTheRestCropTowardTheCursor() {
    // A vertical crop resting at the center of a wide recording, and a cursor on the left.
    let rest = CGRect(x: 0.4, y: 0, width: 0.2, height: 1)
    let segment = ZoomSegment(start: 0, end: 10, scale: 1, focus: .cursor)
    let project = EditProject(segments: [segment])
    #expect(Camera.state(at: 20, project: project, rest: rest) { _ in nil }.visibleRect == rest)
    let state = Camera.state(at: 5, project: project, rest: rest) { _ in CGPoint(x: 0.15, y: 0.5) }
    #expect(abs(state.visibleRect.midX - 0.15) < 1e-9)
    #expect(state.size == rest.size)
    let edge = Camera.state(at: 5, project: project, rest: rest) { _ in CGPoint(x: 0.02, y: 0.5) }
    #expect(abs(edge.visibleOrigin.x) < 1e-9)
}

@Test func autoSegmentsFollowCursorMovementWithoutClicks() {
    // Still until 4 s, then a sweep across the frame until 6 s, then still again.
    let cursor: (Double) -> CGPoint? = { t in
        CGPoint(x: t < 4 ? 0.2 : (t < 6 ? 0.2 + (t - 4) * 0.3 : 0.8), y: 0.5)
    }
    let segments = Camera.autoSegments(clicks: [], cursor: cursor, duration: 12)
    #expect(segments.count == 1)
    #expect(segments[0].start > 2.5 && segments[0].start < 4)
    #expect(segments[0].end > 6 && segments[0].end < 8)
    #expect(segments[0].scale == 1.5)
}

@Test func autoSegmentsIgnoreTwitches() {
    let cursor: (Double) -> CGPoint? = { t in CGPoint(x: (t > 3 && t < 3.2) ? 0.6 : 0.5, y: 0.5) }
    #expect(Camera.autoSegments(clicks: [], cursor: cursor, duration: 10).isEmpty)
}

@Test func oldEditsDecodeWithCursorDefaults() throws {
    let json = #"{"segments":[],"highlightClicks":false}"#
    let edits = try JSONDecoder().decode(EditProject.self, from: Data(json.utf8))
    #expect(edits.highlightClicks == false)
    #expect(edits.showCursor == false)
    #expect(edits.cursorScale == 1.2)
}

@Test func clickPressRisesAndSettles() {
    #expect(cursorPress(-0.1) == 0)
    #expect(abs(cursorPress(0.07) - 1) < 1e-9)
    #expect(cursorPress(0.2) > 0 && cursorPress(0.2) < 1)
    #expect(cursorPress(0.5) == 0)
}
