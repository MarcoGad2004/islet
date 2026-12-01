import XCTest
@testable import Islet

/// The storage cleanup's safety rules and its formatting (2.0). The file tests work in a throwaway folder of their
/// own under ~/Library/Caches, removed afterwards; nothing else on the Mac is touched.
final class StorageCleanupTests: XCTestCase {
    private var sandbox: URL!

    override func setUpWithError() throws {
        sandbox = StorageFiles.library.appendingPathComponent("Caches/com.marcogad.islet.tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: sandbox)
    }

    private func file(_ name: String, bytes: Int = 4096, age: TimeInterval) throws -> URL {
        let url = sandbox.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
        return url
    }

    // MARK: Safety

    func testNeverOutsideTheHomeFolder() {
        XCTAssertFalse(StorageFiles.mayRemove(URL(fileURLWithPath: "/System/Library")))
        XCTAssertFalse(StorageFiles.mayRemove(URL(fileURLWithPath: "/Applications/Safari.app")))
        XCTAssertFalse(StorageFiles.mayRemove(URL(fileURLWithPath: NSTemporaryDirectory())))
        XCTAssertFalse(StorageFiles.mayRemove(StorageFiles.home))
        // ".." can't climb out.
        XCTAssertFalse(StorageFiles.mayRemove(StorageFiles.home.appendingPathComponent("Library/../../")))
    }

    func testNeverTheTopFoldersThemselves() {
        for top in ["Library", "Library/Caches", "Library/Logs", "Documents", "Downloads", "Desktop", ".Trash", "Library/Mobile Documents"] {
            XCTAssertFalse(StorageFiles.mayRemove(StorageFiles.home.appendingPathComponent(top)), top)
        }
        XCTAssertFalse(StorageFiles.mayRemove(StorageFiles.home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/a.txt")))
        XCTAssertTrue(StorageFiles.mayRemove(sandbox))
    }

    func testSymlinksAreNeverFollowedOrRemovedAsTargets() throws {
        let target = try file("real/keep.bin", age: 7200)
        let link = sandbox.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target.deletingLastPathComponent())
        XCTAssertFalse(StorageFiles.mayRemove(link))
        XCTAssertEqual(StorageFiles.allocatedSize(of: link), 0)
    }

    func testDeleteLeavesFilesChangedInTheLastHour() throws {
        let old = try file("cache/old.bin", age: 7200)
        let fresh = try file("cache/fresh.bin", age: 60)
        var skipped: [String] = []
        let freed = StorageFiles.delete(sandbox.appendingPathComponent("cache"), skipped: &skipped)
        XCTAssertGreaterThan(freed, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path))
        XCTAssertEqual(skipped.count, 1)
    }

    func testDeleteRemovesAQuietFolderWhole() throws {
        _ = try file("dd/a/b/c.o", age: 7200)
        _ = try file("dd/d.o", age: 7200)
        var skipped: [String] = []
        let freed = StorageFiles.delete(sandbox.appendingPathComponent("dd"), skipped: &skipped)
        XCTAssertGreaterThan(freed, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sandbox.appendingPathComponent("dd").path))
        XCTAssertTrue(skipped.isEmpty)
    }

    func testKeepTopEmptiesButKeepsTheFolder() throws {
        _ = try file("app/x.bin", age: 7200)
        var skipped: [String] = []
        _ = StorageFiles.delete(sandbox.appendingPathComponent("app"), keepTop: true, skipped: &skipped)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sandbox.appendingPathComponent("app").path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: sandbox.appendingPathComponent("app").path), [])
    }

    func testDeleteRefusesPlacesOutsideHome() throws {
        let outside = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("islet-test-\(UUID().uuidString)")
        try Data([1]).write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside) }
        var skipped: [String] = []
        XCTAssertEqual(StorageFiles.delete(outside, now: .distantFuture, skipped: &skipped), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
    }

    func testHardLinksCountOnce() throws {
        let a = try file("links/a.bin", bytes: 1_000_000, age: 7200)
        try FileManager.default.linkItem(at: a, to: sandbox.appendingPathComponent("links/b.bin"))
        let size = StorageFiles.allocatedSize(of: sandbox.appendingPathComponent("links"))
        XCTAssertLessThan(size, 1_500_000)
        XCTAssertGreaterThanOrEqual(size, 1_000_000)
    }

    func testAppCachesSkipAppleOpenAppsOursAndDeveloperOnes() {
        let scanner = StorageScanner(runningApps: ["com.example.open"], ownBundleID: "com.marcogad.islet")
        let names = Set(scanner.appCacheItems().compactMap { $0.url?.lastPathComponent })
        XCTAssertFalse(names.contains { $0.hasPrefix("com.apple.") })
        XCTAssertFalse(names.contains("com.example.open"))
        XCTAssertFalse(names.contains("com.marcogad.islet"))
        XCTAssertFalse(names.contains("Homebrew"))
        XCTAssertFalse(names.contains("org.swift.swiftpm"))
    }

    // MARK: Rows

    func testTiersAndActions() {
        for kind in CleanupKind.allCases where kind.tier == .yours {
            XCTAssertEqual(kind.action, .review, "\(kind) is yours: never one click")
            XCTAssertEqual(kind.reviewDisposal, .moveToTrash)
        }
        XCTAssertEqual(CleanupKind.simulators.reviewDisposal, .deleteThroughTool)
        XCTAssertEqual(CleanupKind.xcodeBuildData.action, .clear)
    }

    func testBiggestClearableSkipsReviewRows() {
        var r = CleanupReport()
        r.rows = [CleanupRow(kind: .largeFiles, bytes: 100_000_000_000, detail: "", items: []),
                  CleanupRow(kind: .xcodeBuildData, bytes: 11_000_000_000, detail: "", items: []),
                  CleanupRow(kind: .appCaches, bytes: 4_000_000_000, detail: "", items: [])]
        XCTAssertEqual(r.biggestClearable?.kind, .xcodeBuildData)
        XCTAssertEqual(r.clearableBytes, 15_000_000_000)
        XCTAssertEqual(r.rows(in: .everyone).map(\.kind), [.largeFiles, .appCaches])
    }

    // MARK: Formatting

    func testSizes() {
        XCTAssertEqual(StorageFormat.bytes(0), "Zero KB")
        XCTAssertEqual(StorageFormat.bytes(55_000_000), "55 MB")
        XCTAssertEqual(StorageFormat.bytes(4_300_000_000), "4.3 GB")
        XCTAssertEqual(StorageFormat.bytes(127_100_000_000), "127 GB")
        XCTAssertEqual(StorageFormat.bytes(800), "1 KB")
    }

    func testRates() {
        XCTAssertEqual(StatsFormat.rate(0), "0 KB/s")
        XCTAssertEqual(StatsFormat.rate(120_000), "120 KB/s")
        XCTAssertEqual(StatsFormat.rate(2_400_000), "2.4 MB/s")
        XCTAssertEqual(StatsFormat.rate(350_000_000), "350 MB/s")
    }

    func testNames() {
        XCTAssertEqual(StorageTools.runtimeName("com.apple.CoreSimulator.SimRuntime.iOS-26-1"), "iOS 26.1")
        XCTAssertEqual(StorageScanner.displayName(forCache: "com.spotify.client"), "Spotify")
        XCTAssertEqual(StorageScanner.displayName(forCache: "Google"), "Google")
        XCTAssertTrue(StorageScanner.versionKey("9.3 (13E230)").lexicographicallyPrecedes(StorageScanner.versionKey("10.0 (14A345)")))
        XCTAssertTrue(StorageScanner.versionKey("iPhone17,1 18.2 (22C152)").lexicographicallyPrecedes(StorageScanner.versionKey("iPhone17,1 26.1 (23B85)")))
    }

    func testNetworkInterfacesCounted() {
        XCTAssertTrue(NetworkReader.counts("en0"))
        XCTAssertTrue(NetworkReader.counts("pdp_ip0"))
        XCTAssertFalse(NetworkReader.counts("lo0"))
        XCTAssertFalse(NetworkReader.counts("awdl0"))
        XCTAssertFalse(NetworkReader.counts("utun3"))
    }

    func testDiskSplitAddsUp() {
        var d = StartupDisk()
        d.total = 494_000_000_000
        d.free = 150_000_000_000
        d.available = 195_000_000_000
        d.appsAndFiles = 230_000_000_000
        XCTAssertEqual(d.purgeable, 45_000_000_000)
        XCTAssertEqual(d.macOS, 494_000_000_000 - 150_000_000_000 - 230_000_000_000 - 45_000_000_000)
    }
}
