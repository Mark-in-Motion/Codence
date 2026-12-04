import Foundation

/// Keeps reset events and their comparison baseline in one atomic Application Support file.
@MainActor
final class FileBackedResetHistoryStore {
    private struct Archive: Codable {
        var lastPollAt: Date?
        var baseline: ResetObservation?
        var coverageIDs: [ResetQuota: UUID] = [:]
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
            archive.baseline = nil
            archive.coverageIDs = [:]
            archive.latestExpected = [:]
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
        }

        var usable: [ResetQuota: ResetReading] = [:]
        var detected: [ResetEvent] = []
        for quota in ResetQuota.allCases {
            guard let reading = current.quotas[quota], Self.isUsable(reading, quota: quota, at: current.receivedAt),
                  archive.latestExpected[quota].map({ reading.expectedAt.timeIntervalSince($0) >= -60 }) ?? true else {
                archive.coverageIDs.removeValue(forKey: quota)
                continue
            }
            usable[quota] = reading
            archive.latestExpected[quota] = max(reading.expectedAt, archive.latestExpected[quota] ?? reading.expectedAt)
            if comparable, let previous, let before = previous.quotas[quota],
               let coverageID = archive.coverageIDs[quota],
               current.receivedAt.timeIntervalSince(previous.startedAt) <= quota.maximumGap {
                if let event = Self.detect(quota, before: before, after: reading, previous: previous,
                                           current: current, coverageID: coverageID, history: events) {
                    detected.append(event)
                }
            } else {
                archive.coverageIDs[quota] = UUID()
            }
        }
        if detected.count == 2, Self.mayBeSimultaneous(detected[0], detected[1]) {
            let sharedID = UUID()
            for index in detected.indices { detected[index].relatedObservationID = sharedID }
        }
        events.append(contentsOf: detected)
        archive.baseline = ResetObservation(accountKey: current.accountKey, bucket: current.bucket,
                                            plan: current.plan, startedAt: current.startedAt,
                                            receivedAt: current.receivedAt, quotas: usable)
        archive.eventsByAccount[current.accountKey] = events
        try save(archive)
        return events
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

    func breakContinuity() throws {
        var archive = try load()
        guard archive.baseline != nil else { return }
        archive.baseline = nil
        archive.coverageIDs = [:]
        archive.latestExpected = [:]
        try save(archive)
    }

    private static func isUsable(_ reading: ResetReading, quota: ResetQuota, at time: Date) -> Bool {
        (0...100).contains(reading.remaining) &&
        reading.expectedAt >= time &&
        reading.expectedAt.timeIntervalSince(time) <= Double(quota.rawValue) * 60 + 60
    }

    private static func mayBeSimultaneous(_ first: ResetEvent, _ second: ResetEvent) -> Bool {
        let firstStart = first.current.expectedAt.addingTimeInterval(-Double(first.quota.rawValue) * 60)
        let secondStart = second.current.expectedAt.addingTimeInterval(-Double(second.quota.rawValue) * 60)
        return abs(firstStart.timeIntervalSince(secondStart)) <= 60 &&
            (first.possibleFrom...first.possibleThrough).contains(firstStart) &&
            (second.possibleFrom...second.possibleThrough).contains(secondStart)
    }

    private static func detect(
        _ quota: ResetQuota, before: ResetReading, after: ResetReading,
        previous: ResetObservation, current: ResetObservation, coverageID: UUID, history: [ResetEvent]
    ) -> ResetEvent? {
        let tolerance: TimeInterval = 60
        let duration = Double(quota.rawValue) * 60
        guard after.expectedAt.timeIntervalSince(before.expectedAt) > tolerance else { return nil }

        let last = history.last { $0.quota == quota }
        guard last.map({ after.expectedAt.timeIntervalSince($0.current.expectedAt) > tolerance }) ?? true else {
            return nil
        }
        let gain = after.remaining - before.remaining
        let evidence: ResetEvidence = gain >= 2 ? .replenished : .countdownOnly
        let minimumEarly = before.expectedAt.timeIntervalSince(current.receivedAt)
        let maximumEarly = before.expectedAt.timeIntervalSince(previous.startedAt)
        let impliedStart = after.expectedAt.addingTimeInterval(-duration)
        let classification: ResetClassification
        if evidence == .replenished && minimumEarly > tolerance {
            classification = .early
        } else if evidence == .replenished && minimumEarly <= 0 && maximumEarly >= 0 &&
                    abs(impliedStart.timeIntervalSince(before.expectedAt)) <= tolerance {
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
            coverageID: coverageID, evidence: evidence, automaticClassification: classification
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
