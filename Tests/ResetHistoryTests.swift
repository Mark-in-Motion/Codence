import XCTest
@testable import Codence

final class ResetHistoryTests: XCTestCase {
    private let origin = Date(timeIntervalSince1970: 1_800_000_000)

    @MainActor
    func testEarlyWeeklyPartialReplenishmentSurvivesRestartAndDuplicatePolls() throws {
        let url = temporaryArchive()
        let before = poll(0, weekly: (22, 400_000))
        XCTAssertTrue(try FileBackedResetHistoryStore(url: url).record(before).isEmpty)

        let store = FileBackedResetHistoryStore(url: url)
        let refresh = poll(300, weekly: (87, 605_000))
        let event = try XCTUnwrap(store.record(refresh).first)
        XCTAssertEqual(event.quota, .weekly)
        XCTAssertEqual(event.classification, .early)
        XCTAssertEqual(event.evidence, .replenished)
        XCTAssertEqual(event.previous.remaining, 22)
        XCTAssertEqual(event.current.remaining, 87)
        XCTAssertEqual(event.netPointsRestored, 65)
        XCTAssertEqual(event.previousObservationAt, origin)
        XCTAssertEqual(event.detectedAt, origin.addingTimeInterval(300))
        XCTAssertEqual(event.minimumSecondsEarly, 399_700)
        XCTAssertEqual(event.maximumSecondsEarly, 400_001)
        XCTAssertNil(event.secondsSincePreviousDetection)

        let reopened = FileBackedResetHistoryStore(url: url)
        XCTAssertEqual(try reopened.record(refresh).map(\.id), [event.id])
        XCTAssertEqual(try reopened.record(poll(600, weekly: (87, 605_000))).map(\.id), [event.id])
        XCTAssertEqual(try reopened.record(poll(400, weekly: (100, 605_100))).map(\.id), [event.id])
    }

    @MainActor
    func testScheduledSimultaneousResetsRetainBothQuotasAndCountOnce() throws {
        let store = FileBackedResetHistoryStore(url: temporaryArchive())
        _ = try store.record(poll(0, weekly: (40, 120), fiveHour: (10, 120)))
        let events = try store.record(poll(180, weekly: (90, 604_920), fiveHour: (80, 18_120)))
        XCTAssertEqual(Set(events.map(\.quota)), [.weekly, .fiveHour])
        XCTAssertTrue(events.allSatisfy { $0.classification == .scheduled })
        XCTAssertNotNil(events.first?.relatedObservationID)
        XCTAssertEqual(events.first?.relatedObservationID, events.last?.relatedObservationID)
        XCTAssertEqual(ResetSummary(events: events).scheduled, 1)
    }

    @MainActor
    func testCountdownOnlyAndRoundingStayUncertain() throws {
        let store = FileBackedResetHistoryStore(url: temporaryArchive())
        _ = try store.record(poll(0, weekly: (50, 100_000), fiveHour: (80, 6000)))
        let events = try store.record(poll(120, weekly: (51, 604_900), fiveHour: (100, 6001)))
        let event = try XCTUnwrap(events.first)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(event.classification, .unknown)
        XCTAssertEqual(event.evidence, .countdownOnly)
        XCTAssertTrue(ResetSummary(events: events).earlyWeekly.isEmpty)
        XCTAssertEqual(ResetSummary(events: events).uncertain, 1)
    }

    @MainActor
    func testIgnoresCacheAndBackwardCountdownReplay() throws {
        let store = FileBackedResetHistoryStore(url: temporaryArchive())
        _ = try store.record(poll(0, weekly: (40, 400_000)))
        XCTAssertTrue(try store.record(poll(90, weekly: (100, 604_870), source: .recoveredCache)).isEmpty)
        let event = try XCTUnwrap(store.record(poll(180, weekly: (90, 604_920))).first)
        XCTAssertEqual(event.previousObservationAt, origin)
        _ = try store.record(poll(300, weekly: (40, 400_000)))
        let replay = try store.record(poll(450, weekly: (90, 604_920)))
        XCTAssertEqual(replay.map(\.id), [event.id])
    }

    @MainActor
    func testAccountPlanMissingWindowAndLongGapPreventCrossComparison() throws {
        let store = FileBackedResetHistoryStore(url: temporaryArchive())
        _ = try store.record(poll(0, weekly: (40, 100_000)))
        XCTAssertTrue(try store.record(poll(120, weekly: (95, 604_900), account: "other")).isEmpty)
        XCTAssertTrue(try store.record(poll(240, weekly: (95, 605_000))).isEmpty)
        XCTAssertTrue(try store.record(poll(360, weekly: (100, 605_120), plan: "pro")).isEmpty)
        _ = try store.record(poll(480, plan: "pro"))
        XCTAssertTrue(try store.record(poll(600, weekly: (20, 605_200), plan: "pro")).isEmpty)
        XCTAssertTrue(try store.record(poll(100_000, weekly: (100, 704_780), plan: "pro")).isEmpty)
        _ = try store.record(poll(100_120, weekly: (40, 704_780), plan: "pro"))
        _ = try store.record(poll(100_240, weekly: (100, 705_000), account: nil, plan: "pro"))
        XCTAssertTrue(try store.record(poll(100_360, weekly: (100, 705_100), plan: "pro")).isEmpty)
    }

    @MainActor
    func testManualClassificationPersistsAndExcludesAutomaticStats() throws {
        let url = temporaryArchive()
        let store = FileBackedResetHistoryStore(url: url)
        _ = try store.record(poll(0, weekly: (30, 100_000)))
        let event = try XCTUnwrap(store.record(poll(120, weekly: (90, 604_900))).first)
        _ = try store.update(accountKey: "first", eventID: event.id, classification: .manual, note: " Confirmed, \"my reset\" ")
        let reopened = FileBackedResetHistoryStore(url: url)
        let events = try reopened.record(poll(180, weekly: (85, 604_900)))
        XCTAssertEqual(events.first?.classification, .manual)
        XCTAssertEqual(events.first?.automaticClassification, .early)
        XCTAssertEqual(events.first?.note, "Confirmed, \"my reset\"")
        XCTAssertEqual(ResetSummary(events: events).manual, 1)
        XCTAssertTrue(ResetSummary(events: events).earlyWeekly.isEmpty)
        XCTAssertThrowsError(try reopened.update(accountKey: "other", eventID: event.id, classification: nil, note: ""))
        XCTAssertEqual(try reopened.update(accountKey: "first", eventID: event.id, classification: nil, note: "").first?.classification,
                       .early)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: ResetHistoryExport.encode(events, json: true)) as? [[String: Any]])
        XCTAssertEqual(json.first?["classification"] as? String, "manual")
        XCTAssertNil(json.first?["accountKey"])
        let csv = String(decoding: try ResetHistoryExport.encode(events, json: false), as: UTF8.self)
        XCTAssertTrue(csv.contains("\"Confirmed, \"\"my reset\"\"\""))
        XCTAssertTrue(csv.contains("\"manual\""))
    }

    @MainActor
    func testEarlyWeeklySummaryUsesEstimatedIntervalsAndBreaksAtManualEvent() throws {
        let store = FileBackedResetHistoryStore(url: temporaryArchive())
        _ = try store.record(poll(0, weekly: (30, 50_000)))
        _ = try store.record(poll(120, weekly: (90, 604_900)))
        _ = try store.record(poll(10_000, weekly: (30, 604_900)))
        _ = try store.record(poll(10_120, weekly: (90, 614_900)))
        _ = try store.record(poll(20_000, weekly: (20, 614_900)))
        let events = try store.record(poll(20_120, weekly: (90, 624_900)))
        let summary = ResetSummary(events: events)
        XCTAssertEqual(summary.earlyWeekly.count, 3)
        XCTAssertEqual(summary.averageEarlyInterval, 10_000)
        XCTAssertEqual(summary.totalRestored, 190)
        XCTAssertEqual(summary.earlyWeekly.last?.secondsSincePreviousDetection, 10_000)
        XCTAssertEqual(summary.averageTimeGained, events.map { ($0.minimumSecondsEarly + $0.maximumSecondsEarly) / 2 }.reduce(0, +) / 3)
        let corrected = try store.update(accountKey: "first", eventID: events[1].id, classification: .manual, note: "")
        XCTAssertNil(ResetSummary(events: corrected).averageEarlyInterval)
    }

    @MainActor
    func testAccountSwitchPreservesEachAccountsOwnHistory() throws {
        let store = FileBackedResetHistoryStore(url: temporaryArchive())
        _ = try store.record(poll(0, weekly: (15, 90_000)))
        let first = try store.record(poll(120, weekly: (70, 604_900)))
        XCTAssertTrue(try store.record(poll(240, weekly: (15, 50_000), account: "other")).isEmpty)
        let other = try store.record(poll(360, weekly: (70, 605_100), account: "other"))
        XCTAssertEqual(other.count, 1)
        XCTAssertNotEqual(first.first?.id, other.first?.id)
        XCTAssertEqual(try store.record(poll(480, weekly: (100, 605_200))).map(\.id), first.map(\.id))
    }

    @MainActor
    func testAuthenticationBreakStartsFreshCoverageWithoutDeletingEvents() throws {
        let store = FileBackedResetHistoryStore(url: temporaryArchive())
        _ = try store.record(poll(0, weekly: (20, 50_000)))
        let first = try XCTUnwrap(store.record(poll(120, weekly: (80, 604_900))).first)
        _ = try store.record(poll(240, weekly: (25, 604_900)))
        try store.breakContinuity()

        let afterSignIn = try store.record(poll(360, weekly: (90, 605_120)))
        XCTAssertEqual(afterSignIn.map(\.id), [first.id])
        _ = try store.record(poll(480, weekly: (20, 605_120)))
        let events = try store.record(poll(600, weekly: (80, 605_380)))
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events.last?.previousResetDetectedAt, first.detectedAt)
        XCTAssertNil(ResetSummary(events: events).averageEarlyInterval)
    }

    private func poll(
        _ second: TimeInterval, weekly: (Double, TimeInterval)? = nil,
        fiveHour: (Double, TimeInterval)? = nil, account: String? = "first",
        plan: String = "plus", source: SnapshotSource = .liveFetch
    ) -> UsageSnapshot {
        let time = origin.addingTimeInterval(second)
        var quotas: [ResetQuota: ResetReading] = [:]
        quotas[.weekly] = weekly.map { ResetReading(remaining: $0.0, expectedAt: origin.addingTimeInterval($0.1)) }
        quotas[.fiveHour] = fiveHour.map { ResetReading(remaining: $0.0, expectedAt: origin.addingTimeInterval($0.1)) }
        return UsageSnapshot(sessionUsagePercent: 100 - (fiveHour?.0 ?? 100),
                             weeklyUsagePercent: 100 - (weekly?.0 ?? 100),
                             sessionResetsAt: quotas[.fiveHour]?.expectedAt, weeklyResetsAt: quotas[.weekly]?.expectedAt,
                             fetchedAt: time, displayedAt: time, source: source,
                             syncStatus: source == .liveFetch ? .live : .stale, isLastKnownGood: true,
                             resetObservation: account.map {
                                 ResetObservation(accountKey: $0, bucket: "codex", plan: plan,
                                                  startedAt: time.addingTimeInterval(-1), receivedAt: time, quotas: quotas)
                             })
    }

    private func temporaryArchive() -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("reset_history.json")
    }
}
