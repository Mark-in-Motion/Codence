import Foundation

/// Keeps reset events and their comparison baseline in one atomic Application Support file.
@MainActor
final class FileBackedResetHistoryStore {
    private struct Archive: Codable {
        var lastPollAt: Date?
        var interrupted: Bool?
        var baseline: ResetObservation?
        var coverageIDs: [ResetQuota: UUID] = [:]
        var observationsByQuota: [ResetQuota: ResetObservation]?
        var latestExpected: [ResetQuota: Date] = [:]
        var eventsByAccount: [String: [ResetEvent]] = [:]
    }

    private let url: URL

    init(url: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Codence/History/reset_history.json")) {
        self.url = url
    }

    func record(_ snapshot: UsageSnapshot) throws -> [ResetEvent] {
        guard snapshot.source == .liveFetch, snapshot.syncStatus == .live, snapshot.isLastKnownGood else {
            return []
        }
        var archive = try load()
        let current = snapshot.resetObservation
        guard archive.lastPollAt.map({ snapshot.fetchedAt > $0 }) ?? true,
              current.map({ $0.receivedAt == snapshot.fetchedAt && $0.startedAt <= $0.receivedAt }) ?? true else {
            return current.flatMap { archive.eventsByAccount[$0.accountKey] } ?? []
        }
        if let current, let lastPoll = archive.lastPollAt, current.startedAt < lastPoll {
            return archive.eventsByAccount[current.accountKey] ?? []
        }
        archive.lastPollAt = snapshot.fetchedAt
        guard let current else {
            archive.interrupted = true
            try save(archive)
            return []
        }

        var events = archive.eventsByAccount[current.accountKey] ?? []
        let previous = archive.baseline
        let comparable = previous.map {
            $0.accountKey == current.accountKey && $0.bucket == current.bucket && $0.plan == current.plan
        } ?? false
        if !comparable {
            archive.coverageIDs = [:]
            archive.latestExpected = [:]
            archive.observationsByQuota = nil
        }

        var observations = archive.observationsByQuota ?? [:]
        var usable: [ResetQuota: ResetReading] = [:]
        var detected: [ResetEvent] = []
        for quota in ResetQuota.allCases {
            guard let reading = current.quotas[quota], Self.isUsable(reading, quota: quota, at: current.receivedAt) else {
                observations.removeValue(forKey: quota)
                archive.coverageIDs.removeValue(forKey: quota)
                archive.latestExpected.removeValue(forKey: quota)
                continue
            }
            let state = reading.windowState(for: quota, observedAt: current.receivedAt)
            guard comparable, let previous = observations[quota] ?? previous, let before = previous.quotas[quota],
                  let coverageID = archive.coverageIDs[quota],
                  before.windowState(for: quota, observedAt: previous.receivedAt) != .notStarted else {
                observations[quota] = current
                usable[quota] = reading
                archive.coverageIDs[quota] = archive.coverageIDs[quota] ?? UUID()
                archive.latestExpected[quota] = state == .notStarted ? nil : reading.expectedAt
                continue
            }

            let expected = archive.latestExpected[quota] ?? before.expectedAt
            // A replayed older schedule must not replace the reading used to detect a gain.
            guard state == .notStarted || reading.expectedAt.timeIntervalSince(expected) >= -60 else {
                usable[quota] = before
                continue
            }
            observations[quota] = current
            usable[quota] = reading
            let gap = archive.interrupted == true ||
                current.receivedAt.timeIntervalSince(previous.startedAt) > quota.maximumGap
            if gap { archive.coverageIDs[quota] = UUID() }
            if let event = Self.detect(quota, before: before, after: reading, expected: expected, state: state,
                                       previous: previous, current: current,
                                       coverageID: archive.coverageIDs[quota] ?? coverageID, gap: gap, history: events) {
                detected.append(event)
                if event.evidence == .replenished {
                    archive.latestExpected[quota] = state == .notStarted ? nil : reading.expectedAt
                }
            } else if state != .notStarted {
                archive.latestExpected[quota] = expected
            }
        }
        if detected.count == 2, Self.mayBeSimultaneous(detected[0], detected[1]) {
            let sharedID = UUID()
            for index in detected.indices { detected[index].relatedObservationID = sharedID }
        }
        events.append(contentsOf: detected)
        archive.interrupted = nil
        archive.observationsByQuota = observations
        archive.baseline = ResetObservation(accountKey: current.accountKey, bucket: current.bucket,
                                            plan: current.plan, startedAt: current.startedAt,
                                            receivedAt: current.receivedAt, quotas: usable)
        archive.eventsByAccount[current.accountKey] = events
        try save(archive)
        return events
    }

    func expectedResets(accountKey: String) throws -> [ResetQuota: Date] {
        let archive = try load()
        return archive.baseline?.accountKey == accountKey ? archive.latestExpected : [:]
    }

    func update(accountKey: String, eventID: UUID, classification: ResetClassification?, note: String) throws -> [ResetEvent] {
        var archive = try load()
        guard var events = archive.eventsByAccount[accountKey],
              let index = events.firstIndex(where: { $0.id == eventID }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        events[index].classificationOverride = classification
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        events[index].note = trimmed.isEmpty ? nil : trimmed
        archive.eventsByAccount[accountKey] = events
        try save(archive)
        return events
    }

    func markCoverageInterrupted() throws {
        var archive = try load()
        guard archive.baseline != nil, archive.interrupted != true else { return }
        archive.interrupted = true
        try save(archive)
    }

    private static func isUsable(_ reading: ResetReading, quota: ResetQuota, at time: Date) -> Bool {
        (0...100).contains(reading.remaining) &&
        reading.expectedAt >= time &&
        reading.expectedAt.timeIntervalSince(time) <= Double(quota.rawValue) * 60 + 60
    }

    private static func mayBeSimultaneous(_ first: ResetEvent, _ second: ResetEvent) -> Bool {
        guard first.current.windowState(for: first.quota, observedAt: first.detectedAt) != .notStarted,
              second.current.windowState(for: second.quota, observedAt: second.detectedAt) != .notStarted else {
            return false
        }
        let firstStart = first.current.expectedAt.addingTimeInterval(-Double(first.quota.rawValue) * 60)
        let secondStart = second.current.expectedAt.addingTimeInterval(-Double(second.quota.rawValue) * 60)
        return abs(firstStart.timeIntervalSince(secondStart)) <= 60 &&
            (first.possibleFrom...first.possibleThrough).contains(firstStart) &&
            (second.possibleFrom...second.possibleThrough).contains(secondStart)
    }

    private static func detect(
        _ quota: ResetQuota, before: ResetReading, after: ResetReading, expected: Date, state: QuotaWindowState,
        previous: ResetObservation, current: ResetObservation, coverageID: UUID, gap: Bool, history: [ResetEvent]
    ) -> ResetEvent? {
        let tolerance: TimeInterval = 60
        let gain = after.remaining - before.remaining
        let impliedStart = after.expectedAt.addingTimeInterval(-quota.duration)
        let advanced = after.expectedAt.timeIntervalSince(expected) > tolerance
        let replenished = gain > 0 && (advanced || state == .notStarted)
        // An idle successor has no fixed schedule. Active countdown changes only
        // warrant investigation if the implied new start overlaps the poll range.
        guard replenished || (state != .notStarted && advanced &&
                              impliedStart >= previous.startedAt && impliedStart <= current.receivedAt) else {
            return nil
        }
        let evidence: ResetEvidence = replenished ? .replenished : .countdownOnly
        let latest = history.last { $0.quota == quota }
        if !replenished, latest?.current.expectedAt == after.expectedAt { return nil }
        let last = history.last { $0.quota == quota && $0.evidence == .replenished }
        let minimumEarly = expected.timeIntervalSince(current.receivedAt)
        let maximumEarly = expected.timeIntervalSince(previous.startedAt)
        let classification: ResetClassification
        if replenished && !gap && minimumEarly > tolerance {
            classification = .early
        } else if replenished && !gap && minimumEarly <= 0 && maximumEarly >= 0 &&
                    abs((state == .notStarted ? current.receivedAt : impliedStart).timeIntervalSince(expected)) <= tolerance {
            classification = .scheduled
        } else {
            classification = .unknown
        }
        return ResetEvent(
            id: UUID(), quota: quota, previous: before, current: after, netPointsRestored: gain,
            detectedAt: current.receivedAt, previousObservationAt: previous.receivedAt,
            possibleFrom: previous.startedAt, possibleThrough: current.receivedAt,
            previousResetDetectedAt: last?.detectedAt,
            secondsSincePreviousDetection: last.map { current.receivedAt.timeIntervalSince($0.detectedAt) },
            minimumSecondsEarly: minimumEarly, maximumSecondsEarly: maximumEarly,
            coverageID: coverageID, evidence: evidence, automaticClassification: classification,
            expectedResetAt: expected
        )
    }

    private func load() throws -> Archive {
        guard FileManager.default.fileExists(atPath: url.path) else { return Archive() }
        return try JSONDecoder().decode(Archive.self, from: Data(contentsOf: url))
    }

    private func save(_ archive: Archive) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(archive).write(to: url, options: .atomic)
    }
}
