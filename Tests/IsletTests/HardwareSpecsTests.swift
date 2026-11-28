import XCTest
@testable import Islet

final class HardwareSpecsTests: XCTestCase {
    func testWording() {
        var s = HardwareSpecs()
        s.cpuCores = 12
        s.coreKinds = [.init(name: "Performance", count: 8), .init(name: "Efficiency", count: 4)]
        XCTAssertEqual(s.cpuDetail, "12 cores: 8 performance, 4 efficiency")
        s.gpuCores = 16; s.metal = "Metal 4"; s.rayTracing = true
        XCTAssertEqual(s.gpuDetail, "16 cores · Metal 4 · Ray tracing")
        s.memoryBytes = 51_539_607_552; s.memoryType = "LPDDR5"; s.memoryMaker = "Hynix"
        XCTAssertEqual(s.memoryTitle, "48 GB")
        XCTAssertEqual(s.memoryDetail, "LPDDR5 · Hynix")
    }

    func testLeavesOutWhatIsUnknown() {
        var s = HardwareSpecs()
        XCTAssertNil(s.cpuDetail); XCTAssertNil(s.gpuDetail); XCTAssertNil(s.memoryTitle); XCTAssertNil(s.memoryDetail)
        s.cpuCores = 8
        s.coreKinds = [.init(name: "Performance", count: 8)]
        XCTAssertEqual(s.cpuDetail, "8 cores")
        s.memoryType = "LPDDR5"
        XCTAssertEqual(s.memoryDetail, "LPDDR5")
    }

    func testMemoryFromSystemInformation() {
        let m = HardwareSpecs.parseMemory(Data(#"{"SPMemoryDataType":[{"dimm_manufacturer":"Hynix","dimm_type":"LPDDR5","SPMemoryDataType":"48 GB"}]}"#.utf8))
        XCTAssertEqual(m.type, "LPDDR5"); XCTAssertEqual(m.maker, "Hynix")
        let none = HardwareSpecs.parseMemory(Data("{}".utf8))
        XCTAssertNil(none.type); XCTAssertNil(none.maker)
    }

    func testReadsThisMac() {
        let s = HardwareSpecs.read()
        XCTAssertNotNil(s.chip)
        XCTAssertGreaterThan(s.cpuCores ?? 0, 0)
        XCTAssertNotNil(s.memoryTitle)
        if s.coreKinds.count > 1 { XCTAssertEqual(s.coreKinds.map(\.count).reduce(0, +), s.cpuCores) }
    }
}
