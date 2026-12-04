import Foundation

enum ResetQuota: Int, Codable, CaseIterable {
    case weekly = 10_080
    case fiveHour = 300

    var title: String { self == .weekly ? "Weekly" : "Five-hour" }
    var maximumGap: TimeInterval { self == .weekly ? 86_400 : 3_600 }
}

enum ResetClassification: String, Codable, CaseIterable {
    case scheduled, early, manual, unknown
    var title: String { rawValue.capitalized }
}

enum ResetEvidence: String, Codable {
    case replenished, countdownOnly

    var title: String {
        self == .replenished ? "Replenishment observed" : "Suspected · countdown changed"
    }
}

struct ResetReading: Codable, Equatable {
    let remaining: Double
    let expectedAt: Date
}

struct ResetObservation: Codable, Equatable {
    let accountKey: String
    let bucket: String
    let plan: String?
    let startedAt: Date
    let receivedAt: Date
    let quotas: [ResetQuota: ResetReading]
}

struct ResetEvent: Codable, Identifiable {
    let id: UUID
    let quota: ResetQuota
    let previous: ResetReading
    let current: ResetReading
    let netPointsRestored: Double
    let detectedAt: Date
    let previousObservationAt: Date
    let possibleFrom: Date
    let possibleThrough: Date
    let previousResetDetectedAt: Date?
    let secondsSincePreviousDetection: TimeInterval?
    // Positive values indicate an early reset. The range can straddle the schedule.
    let minimumSecondsEarly: TimeInterval
    let maximumSecondsEarly: TimeInterval
    let coverageID: UUID
    let evidence: ResetEvidence
    let automaticClassification: ResetClassification
    var classificationOverride: ResetClassification?
    var note: String?
    var relatedObservationID: UUID?

    var classification: ResetClassification { classificationOverride ?? automaticClassification }
    var midpoint: Date { possibleFrom.addingTimeInterval(possibleThrough.timeIntervalSince(possibleFrom) / 2) }
}

struct ResetSummary {
    let earlyWeekly: [ResetEvent]
    let scheduled: Int
    let manual: Int
    let uncertain: Int
    let averageEarlyInterval: TimeInterval?
    let averageTimeGained: TimeInterval?
    let totalRestored: Double

    init(events: [ResetEvent]) {
        let confirmed = events.filter { $0.evidence == .replenished }
        earlyWeekly = confirmed.filter { $0.quota == .weekly && $0.classification == .early }
            .sorted { $0.detectedAt < $1.detectedAt }
        let earlyIDs = Set(earlyWeekly.map(Self.groupID))
        let remainingGroups = Dictionary(grouping: events.filter { !earlyIDs.contains(Self.groupID($0)) },
                                         by: Self.groupID)
        var counts: [ResetClassification: Int] = [:]
        for group in remainingGroups.values {
            if group.contains(where: { $0.classification == .manual }) {
                counts[.manual, default: 0] += 1
            } else if group.contains(where: { $0.evidence == .replenished && $0.classification == .scheduled }) {
                counts[.scheduled, default: 0] += 1
            } else if group.contains(where: { $0.evidence == .countdownOnly || $0.classification == .unknown }) {
                counts[.unknown, default: 0] += 1
            }
        }
        scheduled = counts[.scheduled, default: 0]
        manual = counts[.manual, default: 0]
        uncertain = counts[.unknown, default: 0]
        // An excluded weekly event breaks the interval because it may have restarted the quota.
        let weekly = events.filter { $0.quota == .weekly }.sorted { $0.detectedAt < $1.detectedAt }
        var previousEarly: ResetEvent?
        var intervals: [TimeInterval] = []
        for event in weekly {
            guard event.evidence == .replenished,
                  event.classification == .early || event.classification == .scheduled else {
                previousEarly = nil
                continue
            }
            guard event.classification == .early else { continue }
            if let previousEarly, previousEarly.coverageID == event.coverageID {
                intervals.append(event.midpoint.timeIntervalSince(previousEarly.midpoint))
            }
            previousEarly = event
        }
        averageEarlyInterval = Self.average(intervals)
        averageTimeGained = Self.average(earlyWeekly.filter { $0.minimumSecondsEarly > 0 }
            .map { ($0.minimumSecondsEarly + $0.maximumSecondsEarly) / 2 })
        totalRestored = earlyWeekly.reduce(0) { $0 + $1.netPointsRestored }
    }

    private static func groupID(_ event: ResetEvent) -> UUID {
        event.relatedObservationID ?? event.id
    }

    private static func average(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}

enum ResetHistoryExport {
    static func encode(_ events: [ResetEvent], json: Bool) throws -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .custom { date, encoder in
                var container = encoder.singleValueContainer()
                try container.encode(formatter.string(from: date))
            }
            return try encoder.encode(events.map(ExportEvent.init))
        }
        let header = [
            "id", "quota_minutes", "previous_remaining_percent", "new_remaining_percent", "net_points_restored",
            "previous_expected_at", "next_expected_at", "detected_at", "previous_observation_at",
            "possible_reset_from", "possible_reset_through", "previous_reset_detected_at",
            "seconds_since_previous_detection", "minimum_seconds_early", "maximum_seconds_early",
            "evidence", "classification", "automatic_classification", "classification_override", "related_observation_id", "coverage_id", "note"
        ]
        let rows = events.map { event -> [String] in
            [
                event.id.uuidString, String(event.quota.rawValue), String(event.previous.remaining),
                String(event.current.remaining), String(event.netPointsRestored),
                formatter.string(from: event.previous.expectedAt), formatter.string(from: event.current.expectedAt),
                formatter.string(from: event.detectedAt), formatter.string(from: event.previousObservationAt),
                formatter.string(from: event.possibleFrom), formatter.string(from: event.possibleThrough),
                event.previousResetDetectedAt.map { formatter.string(from: $0) } ?? "",
                event.secondsSincePreviousDetection.map { String($0) } ?? "",
                String(event.minimumSecondsEarly), String(event.maximumSecondsEarly), event.evidence.rawValue,
                event.classification.rawValue, event.automaticClassification.rawValue,
                event.classificationOverride?.rawValue ?? "", event.relatedObservationID?.uuidString ?? "",
                event.coverageID.uuidString, spreadsheetText(event.note ?? "")
            ]
        }
        let csv = ([header] + rows).map { row in
            row.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: ",")
        }.joined(separator: "\r\n") + "\r\n"
        return Data(csv.utf8)
    }

    private struct ExportEvent: Encodable {
        let event: ResetEvent

        private enum CodingKeys: String, CodingKey { case classification }

        func encode(to encoder: Encoder) throws {
            try event.encode(to: encoder)
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(event.classification, forKey: .classification)
        }
    }

    private static func spreadsheetText(_ text: String) -> String {
        guard let first = text.trimmingCharacters(in: .whitespacesAndNewlines).first,
              "=+-@".contains(first) else { return text }
        return "'" + text
    }
}
