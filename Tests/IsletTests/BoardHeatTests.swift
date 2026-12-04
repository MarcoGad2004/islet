import XCTest
@testable import Islet

final class BoardHeatTests: XCTestCase {
    func testWhichDrawing() {
        XCTAssertEqual(BoardDetect.kind(chip: "Apple M4 Pro", fanCount: 2, hasBattery: true), .pro)
        XCTAssertEqual(BoardDetect.kind(chip: "Apple M5", fanCount: 0, hasBattery: true), .air)
        XCTAssertEqual(BoardDetect.kind(chip: "Apple A18 Pro", fanCount: 0, hasBattery: true), .neo)
        // No drawing: desktops, Intel, the one-fan 13″ Pro.
        XCTAssertNil(BoardDetect.kind(chip: "Apple M4 Pro", fanCount: 1, hasBattery: false))
        XCTAssertNil(BoardDetect.kind(chip: "Intel(R) Core(TM) i9", fanCount: 2, hasBattery: true))
        XCTAssertNil(BoardDetect.kind(chip: "Apple M2", fanCount: 1, hasBattery: true))
        XCTAssertNil(BoardDetect.kind(chip: nil, fanCount: 2, hasBattery: true))
    }

    /// The keys an M4 Pro has (RESEARCH.md "Board heat map sensors").
    private let m4Pro = ["Tp01", "Tp05", "Tp1i", "Te04", "Te05", "Tg04", "Tg05", "TH0x", "TH0a", "TPD0", "TPD1", "TVD0", "TVV0",
                         "TW0P", "TB0T", "TB1T", "TB2T", "TaLT", "TaLW", "TaRT", "TaRW", "Ts0P"]

    func testSensorsFound() {
        let k = BoardSensors.keys(from: m4Pro)
        XCTAssertEqual(Set(k["cpuP"] ?? []), ["Tp01", "Tp05", "Tp1i"])
        XCTAssertEqual(k["ssd"], ["TH0x"])
        XCTAssertEqual(Set(k["pmu"] ?? []), ["TPD0", "TPD1"])
        XCTAssertEqual(k["wifi"], ["TW0P"])
        XCTAssertEqual(k["TB1T"], ["TB1T"])
        XCTAssertNil(k["mem"], "no Mac has a memory sensor of its own")
        // A Mac without some keys just leaves those parts grey.
        XCTAssertNil(BoardSensors.keys(from: ["Tp01"])["wifi"])
    }

    func testPlaceholderReadingsAreDropped() {
        let k = BoardSensors.keys(from: m4Pro)
        let r = BoardSensors.readings(k, ["Tp01": 2.2, "Tp05": -4, "Tp1i": 50, "TB0T": 30])
        XCTAssertEqual(r["cpuP"], 50)
        XCTAssertNil(r["wifi"])
    }

    func testCellsSharePairsOfBatterySensors() {
        let l = BoardLayout.pro
        let r = ["TB0T": 30.0, "TB1T": 31, "TB2T": 32]
        let cells = l.parts.filter { $0.group == .bat }
        XCTAssertEqual(cells.count, 6)
        XCTAssertEqual(cells.map { BoardSensors.temperature(of: $0, in: l, r) }, [30, 30, 31, 31, 32, 32])
        XCTAssertNil(BoardSensors.temperature(of: l.parts.first { $0.id == "memL" }!, in: l, r))
        XCTAssertEqual(BoardSensors.temperature(of: l.parts.first { $0.id == "ssd2" }!, in: l, ["ssd": 40]), 40)
    }

    func testLayouts() {
        for kind in [BoardKind.pro, .air, .neo] {
            let l = BoardLayout.layout(for: kind)
            XCTAssertEqual(Set(l.parts.map(\.id)).count, l.parts.count, "\(kind): part ids are unique")
            XCTAssertGreaterThan(l.outline { $0 }.count, 6)
            for big in [false, true] {
                let g = BoardGeometry(layout: l, big: big)
                for p in l.parts where p.radius == nil {
                    XCTAssertTrue(BoardLayout.viewBox.contains(g.caseFrame(p)), "\(kind) \(p.id) inside the frame")
                }
            }
        }
        // Air lanes only on the Mac with fans: five per fan.
        XCTAssertEqual(BoardLayout.pro.air.filter { $0.fan == 0 }.count, 5)
        XCTAssertEqual(BoardLayout.pro.air.filter { $0.fan == 1 }.count, 5)
        XCTAssertTrue(BoardLayout.air.air.isEmpty)
    }

    func testBigSizeKeepsTheEdgesAtTheCase() {
        let g = BoardGeometry(layout: .pro, big: true)
        let magsafe = g.caseFrame(BoardLayout.pro.parts.first { $0.id == "ioL" }!)
        XCTAssertEqual(magsafe.minX, 30, accuracy: 0.01)
        let sd = g.caseFrame(BoardLayout.pro.parts.first { $0.id == "sd" }!)
        XCTAssertEqual(sd.maxX, 970, accuracy: 0.01)
    }

    @MainActor func testSmoothingCalmsJitterButFollowsRealChanges() {
        XCTAssertEqual(BoardHeatCard.smooth(nil, 50), 50)
        XCTAssertEqual(BoardHeatCard.smooth(50, 51), 50.25, accuracy: 0.001)   // jitter: a quarter of the way
        XCTAssertGreaterThan(BoardHeatCard.smooth(50, 60), 58)                // a real jump: nearly all of it
    }

    @MainActor func testHeatPipeWarmsFromTheChipOutward() {
        let th = BoardThermals()
        let l = BoardLayout.pro
        th.step(now: 1, layout: l, targets: ["cpuP": 50, "gpu": 45], fanSpeed: 1)
        let cool = th.pipe
        XCTAssertEqual(cool.count, BoardThermals.nodes)
        // The chip jumps 30°C: a moment later the middle of the pipe has warmed more than its ends.
        th.step(now: 1.5, layout: l, targets: ["cpuP": 80, "gpu": 45], fanSpeed: 1)
        let mid = th.pipe[BoardThermals.nodes / 2] - cool[BoardThermals.nodes / 2], end = th.pipe[0] - cool[0]
        XCTAssertGreaterThan(mid, end)
        XCTAssertGreaterThan(end, 0)
        // And the fins are cooler than the pipe over the chip.
        XCTAssertLessThan(th.finTemperature(atX: 200) ?? 99, th.pipe[BoardThermals.nodes / 2])
    }

    /// A red-hot chip makes a red-hot pipe (owner, 2026-12-04): the pipe over the chip settles a few degrees under it and
    /// the fin ends only a few more, cooler with the fans fast than slow.
    @MainActor func testPipeRunsCloseToTheChip() {
        func settled(fanSpeed: Double) -> BoardThermals {
            let th = BoardThermals()
            th.step(now: 1, layout: .pro, targets: ["cpuP": 83, "gpu": 89], fanSpeed: fanSpeed)
            return th
        }
        let fast = settled(fanSpeed: 2.8), slow = settled(fanSpeed: 1)
        let mid = BoardThermals.nodes / 2
        XCTAssertGreaterThan(fast.pipe[mid], 82)
        XCTAssertLessThan(fast.pipe[mid], 89)
        XCTAssertGreaterThan(fast.pipe[0], 75)
        XCTAssertLessThan(fast.pipe[0], slow.pipe[0])
    }
}
