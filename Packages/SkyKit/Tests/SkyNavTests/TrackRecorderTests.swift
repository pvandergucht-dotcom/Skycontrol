import Foundation
import Testing
import SkyCore
@testable import SkyNav

private typealias F = NavFixtures

/// Fixes every `interval` seconds moving north at `gs` from Antwerp; `track`/`alt` per index.
private func stream(count: Int, interval: Double = 1, gs: Double, track: (Int) -> Double = { _ in 0 },
                    alt: (Int) -> Double = { _ in 1500 }, reportSpeed: Bool = true) -> [PositionFix] {
    (0..<count).map { i in
        let t = Double(i) * interval
        let c = Coordinate(F.ebaw.coordinate.latitude + gs * t / 3600 / nmPerDegreeLatitude, F.ebaw.coordinate.longitude)
        return PositionFix(timestamp: F.t0.addingTimeInterval(t), coordinate: c, altitudeFt: alt(i),
                           groundSpeedKt: reportSpeed ? gs : nil, trackTrue: track(i))
    }
}

private func record(_ fixes: [PositionFix], _ configuration: TrackRecorder.Configuration = .init()) -> TrackRecorder {
    var r = TrackRecorder(name: "Test", configuration: configuration)
    for f in fixes { r.record(f) }
    return r
}

private func seconds(_ r: TrackRecorder) -> [Double] { r.points.map { $0.timestamp.timeIntervalSince(F.t0) } }

@Suite struct TrackRecorderTests {
    @Test func cruiseAtOneHertzKeepsEveryFix() {
        // 120 kt = 61.7 m/s: every 1 s fix moved more than 30 m.
        let r = record(stream(count: 61, gs: 120))
        #expect(r.points.count == 61)
    }

    @Test func fourHertzIsThinnedToOneHertz() {
        let r = record(stream(count: 241, interval: 0.25, gs: 120))
        #expect(r.points.count == 61)
        #expect(seconds(r) == (0...60).map(Double.init))
    }

    @Test func taxiIsRecordedEvery30Metres() {
        // 10 kt = 5.14 m/s: 25.7 m after 5 s (not enough), 30.9 m after 6 s.
        let r = record(stream(count: 61, gs: 10))
        #expect(seconds(r) == stride(from: 0.0, through: 60, by: 6).map { $0 })
    }

    @Test func parkedAircraftEveryTenSeconds() {
        let r = record(stream(count: 61, gs: 0))
        #expect(seconds(r) == [0, 10, 20, 30, 40, 50, 60])
    }

    @Test func turnsAndAltitudeChangesAreKept() {
        // Taxiing at 10 kt while turning 10°/s: every fix is a > 5° track change.
        let turning = record(stream(count: 10, gs: 10, track: { Double($0) * 10 }))
        #expect(turning.points.count == 10)
        // The same turn at 3 kt is ignored (track is noise when that slow).
        let slow = record(stream(count: 10, gs: 3, track: { Double($0) * 10 }))
        #expect(slow.points.count == 1)
        // Stationary climb (balloon) at 10 ft/s: > 50 ft after 6 s.
        let climbing = record(stream(count: 13, gs: 0, alt: { 1000 + 10 * Double($0) }))
        #expect(seconds(climbing) == [0, 6, 12])
    }

    @Test func rejectsInvalidAndOutOfOrderFixes() {
        var r = TrackRecorder()
        let first = r.record(F.fix(F.pointA, 10))
        let sameTime = r.record(F.fix(F.pointB, 10))
        let older = r.record(F.fix(F.pointB, 5))
        let notANumber = r.record(F.fix(Coordinate(.nan, 4), 20))
        let outOfRange = r.record(F.fix(Coordinate(50, 200), 21))
        #expect(first)
        #expect(!sameTime, "same timestamp")
        #expect(!older, "older")
        #expect(!notANumber)
        #expect(!outOfRange)
        #expect(r.points.count == 1)
        #expect(r.latestFix?.coordinate == F.pointA)
    }

    @Test func downsamplingKeepsEndsAndOrder() {
        var config = TrackRecorder.Configuration()
        config.maximumPoints = 4  // raised to the minimum of 16
        let fixes = stream(count: 40, gs: 120)
        let r = record(fixes, config)
        // Thinned three times: 17 → 9, 17 → 9, 17 → 9 … ending with 16 points.
        #expect(r.points.count == 16)
        #expect(r.downsampleCount == 3)
        #expect(seconds(r) == [0, 8, 16, 20, 24, 26, 28, 30, 32, 33, 34, 35, 36, 37, 38, 39])
        #expect(r.points.first == fixes.first)
        #expect(r.points.last == fixes.last)
    }

    @Test func trackIncludesTheLatestUnrecordedFix() {
        var r = TrackRecorder(name: "EBAW local", aircraftID: UUID())
        let fixes = stream(count: 4, gs: 0)
        for f in fixes { r.record(f) }
        #expect(r.points.count == 1)
        let track = r.track()
        #expect(track.points.count == 2)
        #expect(track.points.last == fixes.last)
        #expect(track.name == "EBAW local")
        #expect(track.id == r.id)
        #expect(track.aircraftID == r.aircraftID)
        #expect(r.track(includingLatest: false).points.count == 1)
        r.reset()
        #expect(r.points.isEmpty && r.latestFix == nil && r.track().points.isEmpty)
    }

    @Test func statistics() {
        // 2 NM north in 60 s (120 kt), then 60 s stopped; no ground speeds reported.
        let a = PositionFix(timestamp: F.t0, coordinate: F.pointA, altitudeFt: 1000)
        let b = PositionFix(timestamp: F.t0.addingTimeInterval(60),
                            coordinate: Coordinate(50.0 + 2 / nmPerDegreeLatitude, 4.0), altitudeFt: 1500)
        let c = PositionFix(timestamp: F.t0.addingTimeInterval(120), coordinate: b.coordinate, altitudeFt: 1200)
        let s = TrackRecorderStatistics(points: [a, b, c])
        #expect(s.pointCount == 3)
        #expect(near(s.distanceNM, 2, 1e-9))
        #expect(s.durationSeconds == 120)
        #expect(s.maximumAltitudeFt == 1500)
        #expect(near(s.maximumGroundSpeedKt, 120, 1e-6))
        #expect(near(s.averageGroundSpeedKt, 60, 1e-6))
        #expect(s.movingSeconds == 60)
        #expect(near(s.averageMovingGroundSpeedKt, 120, 1e-6))
        // Reported ground speeds take precedence for the maximum.
        let reported = TrackRecorderStatistics(track: RecordedTrack(points: stream(count: 5, gs: 95)))
        #expect(reported.maximumGroundSpeedKt == 95)
        let empty = TrackRecorderStatistics(points: [])
        #expect(empty.pointCount == 0 && empty.durationSeconds == 0 && empty.averageGroundSpeedKt == nil)
        #expect(empty.maximumGroundSpeedKt == nil)
        // The recorder's own statistics.
        #expect(record(stream(count: 61, gs: 120)).statistics.pointCount == 61)
        #expect(near(record(stream(count: 61, gs: 120)).statistics.distanceNM, 2, 1e-6))
    }

    @Test func configurationDecodesLeniently() throws {
        let json = #"{"minimumDistanceM": 50, "maximumPoints": 1.5, "altitudeChangeFt": []}"#
        let c = try JSONDecoder().decode(TrackRecorder.Configuration.self, from: Data(json.utf8))
        #expect(c.minimumDistanceM == 50)
        #expect(c.maximumPoints == 20_000)
        #expect(c.altitudeChangeFt == 50)
    }
}
