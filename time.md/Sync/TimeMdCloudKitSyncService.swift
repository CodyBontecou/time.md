import CloudKit
import Foundation

final class TimeMdCloudKitSyncService {
    static let shared = TimeMdCloudKitSyncService()

    static let containerIdentifier = "iCloud.com.bontecou.time.md"
    static let zoneName = "TimeMdSync"
    static let recordType = "TimeMdDailyUsageSnapshot"
    static let encryptedPayloadKey = "payloadJSON"

    private let container: CKContainer
    private let database: CKDatabase
    private let zoneID = CKRecordZone.ID(zoneName: TimeMdCloudKitSyncService.zoneName, ownerName: CKCurrentUserDefaultName)

    init(containerIdentifier: String = TimeMdCloudKitSyncService.containerIdentifier) {
        self.container = CKContainer(identifier: containerIdentifier)
        self.database = container.privateCloudDatabase
    }

    func accountStatus() async throws -> CKAccountStatus {
        try await withCheckedThrowingContinuation { continuation in
            container.accountStatus { status, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: status)
                }
            }
        }
    }

    func pushToday(date: Date = Date()) async throws -> TimeMdCloudSyncRemoteSnapshot {
        let snapshot = try TimeMdCloudSyncSnapshotBuilder.snapshot(for: date)
        return try await push(snapshot)
    }

    @discardableResult
    func push(_ snapshot: TimeMdCloudSyncDailySnapshot) async throws -> TimeMdCloudSyncRemoteSnapshot {
        try await ensureZone()

        let recordID = CKRecord.ID(recordName: Self.recordName(for: snapshot), zoneID: zoneID)
        let record = (try? await database.record(for: recordID)) ?? CKRecord(recordType: Self.recordType, recordID: recordID)
        let payload = try TimeMdCloudSyncCoding.encoder.encode(snapshot)

        record["schema"] = snapshot.schema as CKRecordValue
        record["schemaVersion"] = snapshot.schemaVersion as CKRecordValue
        record["localDay"] = snapshot.localDay as CKRecordValue
        record["sourceDeviceId"] = snapshot.sourceDeviceId as CKRecordValue
        record["sourcePlatform"] = snapshot.sourcePlatform as CKRecordValue
        record["generatedAt"] = snapshot.generatedAt as CKRecordValue
        record["totalSeconds"] = snapshot.totalSeconds as CKRecordValue
        record["entryCount"] = snapshot.entries.count as CKRecordValue
        if let sourceAppVersion = snapshot.sourceAppVersion {
            record["sourceAppVersion"] = sourceAppVersion as CKRecordValue
        }
        record.encryptedValues[Self.encryptedPayloadKey] = payload as NSData

        let saved = try await database.save(record)
        TimeMdCloudSyncStore.lastPushAt = Date()
        return try remoteSnapshot(from: saved)
    }

    func fetchSnapshots(localDay: String = TimeMdCloudSyncSnapshotBuilder.localDayString()) async throws -> [TimeMdCloudSyncRemoteSnapshot] {
        try await ensureZone()

        let query = CKQuery(
            recordType: Self.recordType,
            predicate: NSPredicate(format: "localDay == %@", localDay)
        )
        query.sortDescriptors = [NSSortDescriptor(key: "sourcePlatform", ascending: true)]

        let result = try await database.records(
            matching: query,
            inZoneWith: zoneID,
            desiredKeys: nil,
            resultsLimit: 200
        )

        return try result.matchResults.map { _, recordResult in
            try remoteSnapshot(from: recordResult.get())
        }.sorted { left, right in
            (left.modifiedAt ?? .distantPast) > (right.modifiedAt ?? .distantPast)
        }
    }

    private func ensureZone() async throws {
        let zone = CKRecordZone(zoneID: zoneID)
        _ = try await database.save(zone)
    }

    private func remoteSnapshot(from record: CKRecord) throws -> TimeMdCloudSyncRemoteSnapshot {
        guard let payload = encryptedPayloadData(from: record) else {
            throw TimeMdCloudSyncError.missingPayload(record.recordID.recordName)
        }

        let snapshot = try TimeMdCloudSyncCoding.decoder.decode(TimeMdCloudSyncDailySnapshot.self, from: payload)
        return TimeMdCloudSyncRemoteSnapshot(
            recordName: record.recordID.recordName,
            modifiedAt: record.modificationDate,
            snapshot: snapshot
        )
    }

    private func encryptedPayloadData(from record: CKRecord) -> Data? {
        if let data = record.encryptedValues[Self.encryptedPayloadKey] as? Data {
            return data
        }
        if let data = record.encryptedValues[Self.encryptedPayloadKey] as? NSData {
            return data as Data
        }
        return nil
    }

    static func recordName(for snapshot: TimeMdCloudSyncDailySnapshot) -> String {
        "daily_\(snapshot.localDay)_\(sanitizedRecordNameComponent(snapshot.sourceDeviceId))"
    }

    private static func sanitizedRecordNameComponent(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
        return String(value.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }).prefix(160).description
    }

    static func accountStatusDescription(_ status: CKAccountStatus) -> String {
        switch status {
        case .available:
            return "Available"
        case .couldNotDetermine:
            return "Could not determine"
        case .noAccount:
            return "No iCloud account"
        case .restricted:
            return "Restricted"
        case .temporarilyUnavailable:
            return "Temporarily unavailable"
        @unknown default:
            return "Unknown"
        }
    }
}

enum TimeMdCloudSyncError: LocalizedError {
    case missingPayload(String)

    var errorDescription: String? {
        switch self {
        case .missingPayload(let recordName):
            return "CloudKit record \(recordName) did not contain an encrypted time.md payload."
        }
    }
}
