// SPDX-License-Identifier: GPL-3.0-only
// Compiled and executed in GitHub Actions against the real patched Core files.

import Foundation

enum TestFailure: Error, CustomStringConvertible {
    case failed(String)
    var description: String {
        switch self {
        case .failed(let msg): return "TEST FAILED: \(msg)"
        }
    }
}

func assertTrue(_ cond: Bool, _ msg: String) throws {
    if !cond { throw TestFailure.failed(msg) }
}

func assertEqual<T: Equatable>(_ lhs: T, _ rhs: T, _ msg: String) throws {
    if lhs != rhs { throw TestFailure.failed("\(msg) (got \(lhs), expected \(rhs))") }
}

@main
struct WalletHardeningTests {
    static func main() throws {
        try testSupportedArtNames()
        try testPruneAlwaysPreservesEarliestOriginalBackup()
        try testLegacyMigrationSafeOnFailureAndSuccess()
        try testApplyAndRestoreRoundTrip()
        try testApplyRollsBackOnMidWriteFailure()
        try testApplyRollsBackOnReadbackMismatch()
        try testRestoreRejectsTraversalAndCorruptBackup()
        try testRedactedScanLogContainsNoCardID()
        print("ALL WalletHardeningTests PASSED (8/8)")
    }

    static func testSupportedArtNames() throws {
        try assertTrue(CardBackupEngine.isSupportedArtName("cardBackgroundCombined@2x.png"), "allow @2x png")
        try assertTrue(CardBackupEngine.isSupportedArtName("cardBackgroundCombined@3x.png"), "allow @3x png")
        try assertTrue(CardBackupEngine.isSupportedArtName("cardBackgroundCombined.pdf"), "allow pdf")
        try assertTrue(!CardBackupEngine.isSupportedArtName("pass.json"), "reject pass.json")
        try assertTrue(!CardBackupEngine.isSupportedArtName("../cardBackgroundCombined@2x.png"), "reject traversal")
        try assertTrue(!CardBackupEngine.isSupportedArtName("sub/cardBackgroundCombined@2x.png"), "reject slash")
    }

    static func testPruneAlwaysPreservesEarliestOriginalBackup() throws {
        var entries: [BackupEntry] = []
        let baseTime: TimeInterval = 1_700_000_000
        for i in 1...12 {
            entries.append(BackupEntry(
                id: String(format: "cardA-b%02d", i),
                cardID: "cardA",
                cardName: "Transit",
                createdAt: Date(timeIntervalSince1970: baseTime + Double(i * 60)),
                fileCount: 2,
                direction: "flash"
            ))
        }
        entries.append(BackupEntry(
            id: "cardB-b01",
            cardID: "cardB",
            cardName: "Other",
            createdAt: Date(timeIntervalSince1970: baseTime),
            fileCount: 1,
            direction: "flash"
        ))

        let toPrune = CardBackupEngine.backupIDsToPrune(entriesNewestFirst: entries, cardID: "cardA", keep: 8)
        try assertEqual(toPrune.count, 4, "should prune 4 intermediate backups out of 12")
        try assertTrue(!toPrune.contains("cardA-b01"), "must NEVER prune earliest original backup")
        try assertTrue(!toPrune.contains("cardA-b12"), "must retain newest backup")
        try assertTrue(!toPrune.contains("cardA-b06"), "must retain 7th newest backup")
        try assertEqual(Set(toPrune), Set(["cardA-b02", "cardA-b03", "cardA-b04", "cardA-b05"]),
                        "must prune only intermediate backups")
        try assertTrue(!toPrune.contains("cardB-b01"), "must not affect other cards")
    }

    static func testLegacyMigrationSafeOnFailureAndSuccess() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("facet-mig-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let legacy = root.appendingPathComponent("legacy", isDirectory: true)
        let dest = root.appendingPathComponent("dest", isDirectory: true)
        let legacyBackupItem = legacy.appendingPathComponent("Backups/b1", isDirectory: true)
        try fm.createDirectory(at: legacyBackupItem, withIntermediateDirectories: true)
        let marker = Data("orig-manifest".utf8)
        try marker.write(to: legacyBackupItem.appendingPathComponent("manifest.json"))
        try Data("{\"c1\":1}".utf8).write(to: legacy.appendingPathComponent("applied.json"))

        // 1. Simulated directory creation failure must keep ALL legacy files intact.
        enum Boom: Error { case denied }
        let failedReport = CardBackupEngine.migrateLegacyBackups(
            legacyBase: legacy,
            destBase: dest,
            fileManager: fm,
            ensureDirectory: { _ in throw Boom.denied }
        )
        try assertEqual(failedReport.failedItems, 1, "failed ensureDirectory counts failed item")
        try assertTrue(fm.fileExists(atPath: legacyBackupItem.appendingPathComponent("manifest.json").path),
                       "legacy backup must remain when migration fails")
        try assertTrue(fm.fileExists(atPath: legacy.appendingPathComponent("applied.json").path),
                       "legacy index must remain when migration fails")

        // 2. Successful migration copies then cleans up legacy files cleanly.
        let okReport = CardBackupEngine.migrateLegacyBackups(
            legacyBase: legacy,
            destBase: dest,
            fileManager: fm,
            ensureDirectory: { try fm.createDirectory(atPath: $0, withIntermediateDirectories: true) }
        )
        try assertEqual(okReport.migratedItems, 1, "should migrate 1 backup item")
        try assertEqual(okReport.failedItems, 0, "no failures")
        try assertTrue(okReport.migratedIndex && okReport.removedLegacyIndex && okReport.removedLegacyBackupsDir,
                       "should migrate index and remove emptied legacy dirs")
        try assertEqual(try Data(contentsOf: dest.appendingPathComponent("Backups/b1/manifest.json")), marker,
                        "migrated backup content matches")
        try assertTrue(!fm.fileExists(atPath: legacy.appendingPathComponent("Backups").path),
                       "emptied legacy Backups dir removed")
    }

    static func makeFixtureCard(fm: FileManager) throws -> (root: URL, passDir: URL, cacheDir: URL, backupsDir: URL) {
        let root = fm.temporaryDirectory.appendingPathComponent("facet-card-\(UUID().uuidString)", isDirectory: true)
        let passDir = root.appendingPathComponent("transit123.pkpass", isDirectory: true)
        let cacheDir = root.appendingPathComponent("transit123.cache", isDirectory: true)
        let backupsDir = root.appendingPathComponent(".facet-backups/Backups", isDirectory: true)
        try fm.createDirectory(at: passDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        try Data("ORIG_2X_PNG".utf8).write(to: passDir.appendingPathComponent("cardBackgroundCombined@2x.png"))
        try Data("ORIG_3X_PNG".utf8).write(to: passDir.appendingPathComponent("cardBackgroundCombined@3x.png"))
        try Data("ORIG_FRONT_CACHE".utf8).write(to: cacheDir.appendingPathComponent("FrontFace"))
        return (root, passDir, cacheDir, backupsDir)
    }

    static func testApplyAndRestoreRoundTrip() throws {
        let fm = FileManager.default
        let f = try makeFixtureCard(fm: fm)
        defer { try? fm.removeItem(at: f.root) }

        let new2x = Data("NEW_2X_PNG".utf8)
        let new3x = Data("NEW_3X_PNG".utf8)
        let res = try CardBackupEngine.applyWithRollback(
            cardsRoot: f.root,
            backupsDirectory: f.backupsDir,
            cardID: "transit123",
            cardName: "Transit Card",
            skins: [
                "cardBackgroundCombined@2x.png": new2x,
                "cardBackgroundCombined@3x.png": new3x,
            ],
            fileManager: fm,
            log: { _ in }
        )
        try assertEqual(res.written, 2, "wrote 2 skins")
        try assertEqual(res.verified, 2, "verified 2 skins")
        try assertEqual(try Data(contentsOf: f.passDir.appendingPathComponent("cardBackgroundCombined@2x.png")), new2x, "2x updated")
        try assertEqual(try Data(contentsOf: f.cacheDir.appendingPathComponent("FrontFace")), Data("corrupted".utf8), "cache invalidated")

        let (cardID, restored) = try CardBackupEngine.restoreFromBackupDirectory(
            backupDir: f.backupsDir.appendingPathComponent(res.backupID, isDirectory: true),
            backupID: res.backupID,
            cardsRoot: f.root,
            fileManager: fm,
            log: { _ in }
        )
        try assertEqual(cardID, "transit123", "restored cardID matches")
        try assertEqual(restored, 3, "restored 2 skins + 1 cache")
        try assertEqual(try Data(contentsOf: f.passDir.appendingPathComponent("cardBackgroundCombined@2x.png")), Data("ORIG_2X_PNG".utf8), "2x restored")
        try assertEqual(try Data(contentsOf: f.passDir.appendingPathComponent("cardBackgroundCombined@3x.png")), Data("ORIG_3X_PNG".utf8), "3x restored")
        try assertEqual(try Data(contentsOf: f.cacheDir.appendingPathComponent("FrontFace")), Data("ORIG_FRONT_CACHE".utf8), "cache restored")
    }

    static func testApplyRollsBackOnMidWriteFailure() throws {
        let fm = FileManager.default
        let f = try makeFixtureCard(fm: fm)
        defer { try? fm.removeItem(at: f.root) }

        enum DiskError: Error { case simulatedFull }
        var didFailOnce = false
        var caughtRolledBack = false
        do {
            _ = try CardBackupEngine.applyWithRollback(
                cardsRoot: f.root,
                backupsDirectory: f.backupsDir,
                cardID: "transit123",
                cardName: "Transit Card",
                skins: [
                    "cardBackgroundCombined@2x.png": Data("NEW_2X_PNG".utf8),
                    "cardBackgroundCombined@3x.png": Data("NEW_3X_PNG".utf8),
                ],
                fileManager: fm,
                writeFile: { url, data in
                    if url.lastPathComponent == "cardBackgroundCombined@3x.png" && !didFailOnce {
                        didFailOnce = true
                        throw DiskError.simulatedFull
                    }
                    try data.write(to: url)
                },
                log: { _ in }
            )
        } catch CardBackupError.rolledBack {
            caughtRolledBack = true
        }
        try assertTrue(caughtRolledBack, "expected CardBackupError.rolledBack")
        try assertEqual(try Data(contentsOf: f.passDir.appendingPathComponent("cardBackgroundCombined@2x.png")),
                        Data("ORIG_2X_PNG".utf8), "first written skin must be rolled back")
        try assertEqual(try Data(contentsOf: f.passDir.appendingPathComponent("cardBackgroundCombined@3x.png")),
                        Data("ORIG_3X_PNG".utf8), "second skin remains original")
        let backups = try fm.contentsOfDirectory(atPath: f.backupsDir.path)
        try assertEqual(backups.count, 1, "published backup must be preserved after rollback")
    }

    static func testApplyRollsBackOnReadbackMismatch() throws {
        let fm = FileManager.default
        let f = try makeFixtureCard(fm: fm)
        defer { try? fm.removeItem(at: f.root) }

        var simulatedMismatchOnce = false
        var caughtRolledBack = false
        do {
            _ = try CardBackupEngine.applyWithRollback(
                cardsRoot: f.root,
                backupsDirectory: f.backupsDir,
                cardID: "transit123",
                cardName: "Transit Card",
                skins: [
                    "cardBackgroundCombined@2x.png": Data("NEW_2X_PNG".utf8),
                    "cardBackgroundCombined@3x.png": Data("NEW_3X_PNG".utf8),
                ],
                fileManager: fm,
                readFile: { url in
                    if url.lastPathComponent == "cardBackgroundCombined@2x.png" && !simulatedMismatchOnce {
                        simulatedMismatchOnce = true
                        return Data("CORRUPT_READBACK".utf8)
                    }
                    return try Data(contentsOf: url)
                },
                log: { _ in }
            )
        } catch CardBackupError.rolledBack {
            caughtRolledBack = true
        }
        try assertTrue(caughtRolledBack, "expected rollback on readback mismatch")
        try assertEqual(try Data(contentsOf: f.passDir.appendingPathComponent("cardBackgroundCombined@2x.png")),
                        Data("ORIG_2X_PNG".utf8), "2x rolled back")
        try assertEqual(try Data(contentsOf: f.passDir.appendingPathComponent("cardBackgroundCombined@3x.png")),
                        Data("ORIG_3X_PNG".utf8), "3x rolled back")
        try assertEqual(try Data(contentsOf: f.cacheDir.appendingPathComponent("FrontFace")),
                        Data("ORIG_FRONT_CACHE".utf8), "cache rolled back")
    }

    static func testRestoreRejectsTraversalAndCorruptBackup() throws {
        let fm = FileManager.default
        let f = try makeFixtureCard(fm: fm)
        defer { try? fm.removeItem(at: f.root) }

        let badDir = f.backupsDir.appendingPathComponent("bad-1", isDirectory: true)
        try fm.createDirectory(at: badDir.appendingPathComponent("files", isDirectory: true),
                               withIntermediateDirectories: true)
        let badManifest = BackupManifest(
            id: "bad-1",
            cardID: "../escape",
            cardName: "Bad",
            createdAt: 1,
            direction: "flash",
            entries: [.init(kind: "skin", target: "cardBackgroundCombined@2x.png", existed: true, storage: "skin__x")]
        )
        try JSONEncoder().encode(badManifest).write(to: badDir.appendingPathComponent("manifest.json"))
        var rejected = false
        do {
            _ = try CardBackupEngine.restoreFromBackupDirectory(
                backupDir: badDir, backupID: "bad-1", cardsRoot: f.root, fileManager: fm, log: { _ in }
            )
        } catch {
            rejected = true
        }
        try assertTrue(rejected, "restore must reject traversal cardID")
    }

    static func testRedactedScanLogContainsNoCardID() throws {
        let line = CardBackupEngine.redactedScanLogLine(count: 3)
        try assertEqual(line, "[wallet] scan: 3 pass(es) found", "redacted scan log format")
    }
}
