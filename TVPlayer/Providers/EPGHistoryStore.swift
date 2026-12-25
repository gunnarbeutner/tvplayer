import Foundation

/// Tvheadend removes EPG events as soon as they finish. Keeping previously
/// observed events locally lets the guide retain useful recent history.
actor EPGHistoryStore {
    static let shared = EPGHistoryStore()

    private struct Payload: Codable {
        var eventsByServer: [String: [TVHeadendEPGEvent]] = [:]
    }

    typealias GuidePublisher = @Sendable (
        _ events: [TVHeadendEPGEvent],
        _ serverIdentifier: String,
        _ observedAt: Date
    ) async -> Void

    private let fileURL: URL?
    private let publishGuide: GuidePublisher
    private var payload: Payload
    private var publishTask: Task<Void, Never>?

    init(
        fileURL: URL? = nil,
        publishGuide: @escaping GuidePublisher = { events, serverIdentifier, observedAt in
            await CloudSyncBridge.shared.publishGuide(
                events: events,
                serverIdentifier: serverIdentifier,
                observedAt: observedAt
            )
        }
    ) {
        self.publishGuide = publishGuide
        let resolvedURL = fileURL ?? FileManager.default.urls(
            for: .cachesDirectory,
            in: .userDomainMask
        )
            .first?
            .appending(path: "tvplayer-epg-history.json")
        self.fileURL = resolvedURL

        if let resolvedURL,
           let data = try? Data(contentsOf: resolvedURL),
           let decoded = try? JSONDecoder().decode(Payload.self, from: data) {
            payload = decoded
        } else {
            payload = Payload()
        }
    }

    func merging(
        freshEvents: [TVHeadendEPGEvent],
        serverIdentifier: String,
        now: Date = Date()
    ) async -> [TVHeadendEPGEvent] {
        let cachedEvents = payload.eventsByServer[serverIdentifier, default: []]
        let retainedHistory = Self.retainedCachedEvents(
            cachedEvents,
            freshEvents: freshEvents,
            now: now
        )

        var eventsByKey: [String: TVHeadendEPGEvent] = [:]
        for event in retainedHistory + freshEvents {
            eventsByKey[key(for: event)] = event
        }

        let oldest = Int64(now.addingTimeInterval(-86_400).timeIntervalSince1970)
        let newest = Int64(now.addingTimeInterval(172_800).timeIntervalSince1970)
        let retained = eventsByKey.values
            .filter { $0.stop > oldest && $0.start < newest }
            .sorted { $0.start < $1.start }

        payload.eventsByServer[serverIdentifier] = retained
        persist()
        // The guide must not wait for CloudKit bookkeeping: publishing runs
        // behind the load, one guide after another so a newer one wins.
        let previous = publishTask
        let publishGuide = publishGuide
        publishTask = Task {
            await previous?.value
            await publishGuide(retained, serverIdentifier, now)
        }
        return retained
    }

    /// Returns once every guide merged so far has been handed to CloudKit
    /// sync. Callers that upload right after a fetch wait for this.
    func waitForCloudPublish() async {
        await publishTask?.value
    }

    func mergeCloudSlice(_ slice: SyncedGuideSlice, now: Date = Date()) {
        mergeCloudSlices([slice], now: now)
    }

    /// Merges a whole batch with a single write: CloudKit delivers hundreds
    /// of slices at once, and the history file is several megabytes.
    func mergeCloudSlices(_ slices: [SyncedGuideSlice], now: Date = Date()) {
        let oldest = Int64(now.addingTimeInterval(-86_400).timeIntervalSince1970)
        let newest = Int64(now.addingTimeInterval(172_800).timeIntervalSince1970)
        var changed = false
        for (serverIdentifier, serverSlices) in Dictionary(grouping: slices, by: \.serverIdentifier) {
            let existing = payload.eventsByServer[serverIdentifier, default: []]
            var byKey: [String: TVHeadendEPGEvent] = [:]
            for event in existing {
                byKey[key(for: event)] = event
            }
            for slice in serverSlices.sorted(by: { $0.observedAt < $1.observedAt }) {
                for event in slice.events {
                    byKey[key(for: event)] = event
                }
            }
            let merged = byKey.values
                .filter { $0.stop > oldest && $0.start < newest }
                .sorted { $0.start < $1.start }
            guard merged != existing else { continue }
            payload.eventsByServer[serverIdentifier] = merged
            changed = true
        }
        if changed { persist() }
    }

    static func retainedCachedEvents(
        _ cachedEvents: [TVHeadendEPGEvent],
        freshEvents: [TVHeadendEPGEvent],
        now: Date
    ) -> [TVHeadendEPGEvent] {
        let freshEventIDs = Set(freshEvents.compactMap(\.eventID))
        let freshBroadcastKeys = Set(freshEvents.map(broadcastKey(for:)))
        let nowTimestamp = Int64(now.timeIntervalSince1970)

        return cachedEvents.filter { cached in
            // A successful fetch is authoritative for current and future
            // events. Retain an absent event only after it has ended, when
            // Tvheadend normally removes it from the live EPG response.
            guard cached.stop <= nowTimestamp else { return false }
            if let eventID = cached.eventID, freshEventIDs.contains(eventID) {
                return false
            }
            return !freshBroadcastKeys.contains(broadcastKey(for: cached))
        }
    }

    private func key(for event: TVHeadendEPGEvent) -> String {
        if let eventID = event.eventID { return "event-\(eventID)" }
        return "\(event.channelUUID ?? "unknown")-\(event.start)"
    }

    private func persist() {
        guard let fileURL,
              let data = try? JSONEncoder().encode(payload)
        else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
    }

    /// Identifies the same broadcast slot independent of Tvheadend's event
    /// id. Start times for the same broadcast have been observed to drift
    /// by a few seconds between grabber runs, so this rounds to the
    /// nearest minute.
    private static func broadcastKey(for event: TVHeadendEPGEvent) -> String {
        let roundedStart = Int64((Double(event.start) / 60).rounded()) * 60
        let title = event.title?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return "\(event.channelUUID ?? "unknown")-\(title)-\(roundedStart)"
    }
}
