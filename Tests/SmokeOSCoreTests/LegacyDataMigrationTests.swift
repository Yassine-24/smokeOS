import XCTest
@testable import SmokeOSCore

final class LegacyDataMigrationTests: XCTestCase {
    func testMigratesLegacyApplicationSupportFolder() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let legacy = base.appendingPathComponent(LegacyDataMigration.legacyApplicationSupportFolderName)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let legacySettings = legacy.appendingPathComponent("settings.json")
        try Data("{\"liveSlackEnabled\":false}".utf8).write(to: legacySettings)

        LegacyDataMigration.migrateApplicationSupport(applicationSupportBase: base)

        let modern = base.appendingPathComponent(SmokeConfig.applicationSupportFolderName)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: modern.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: modern.appendingPathComponent("settings.json").path))
    }
}