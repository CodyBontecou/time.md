import ExpoModulesCore
import Foundation
import UIKit

#if canImport(CloudKit)
import CloudKit
#endif

#if canImport(FamilyControls) && canImport(DeviceActivity) && canImport(ManagedSettings)
import DeviceActivity
import FamilyControls
import ManagedSettings
import SwiftUI
#endif

public class ScrollCostScreenTimeModule: Module {
  public func definition() -> ModuleDefinition {
    Name("ScrollCostScreenTime")

    AsyncFunction("getAuthorizationStatus") { () -> String in
      return self.authorizationStatusString()
    }

    AsyncFunction("requestAuthorization") { () async throws -> String in
      #if canImport(FamilyControls)
      if #available(iOS 16.0, *) {
        try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
        return self.authorizationStatusString()
      }
      #endif

      return "unavailable"
    }

    AsyncFunction("openSettings") { () in
      guard let url = URL(string: UIApplication.openSettingsURLString) else {
        return
      }

      DispatchQueue.main.async {
        UIApplication.shared.open(url)
      }
    }

    AsyncFunction("getDailyUsage") { (startMs: Double, endMs: Double) async throws -> [[String: Any]] in
      #if canImport(DeviceActivity) && canImport(FamilyControls) && canImport(ManagedSettings)
      if #available(iOS 26.4, *) {
        guard AuthorizationCenter.shared.authorizationStatus == .approvedWithDataAccess else {
          return []
        }

        return try await self.deviceActivityUsage(startMs: startMs, endMs: endMs)
      }
      #endif

      return []
    }

    AsyncFunction("getDetailedUsage") { (startMs: Double, endMs: Double) async throws -> [[String: Any]] in
      #if canImport(DeviceActivity) && canImport(FamilyControls) && canImport(ManagedSettings)
      if #available(iOS 26.4, *) {
        guard AuthorizationCenter.shared.authorizationStatus == .approvedWithDataAccess else {
          return []
        }

        return try await self.detailedDeviceActivityUsage(startMs: startMs, endMs: endMs)
      }
      #endif

      return []
    }

    AsyncFunction("scheduleDailyDigest") { (hour: Double, minute: Double, targets: [[String: Any]]) -> Bool in
      // Dynamic end-of-day iOS notifications require a DeviceActivityMonitor extension.
      // The React Native app still falls back to Expo's local notification scheduler.
      return false
    }

    AsyncFunction("cancelDailyDigest") { () in
      return
    }

    AsyncFunction("getICloudAccountStatus") { () async throws -> String in
      #if canImport(CloudKit)
      if #available(iOS 15.0, *) {
        return try await self.cloudKitAccountStatusString()
      }
      #endif

      return "unavailable"
    }

    AsyncFunction("pushCloudKitDailySnapshot") { (localDay: String, sourceDeviceId: String, sourcePlatform: String, payloadJson: String) async throws -> [String: Any] in
      #if canImport(CloudKit)
      if #available(iOS 15.0, *) {
        return try await self.pushCloudKitDailySnapshot(
          localDay: localDay,
          sourceDeviceId: sourceDeviceId,
          sourcePlatform: sourcePlatform,
          payloadJson: payloadJson
        )
      }
      #endif

      return ["ok": false, "error": "unavailable"]
    }

    AsyncFunction("fetchCloudKitDailySnapshots") { (localDay: String) async throws -> [[String: Any]] in
      #if canImport(CloudKit)
      if #available(iOS 15.0, *) {
        return try await self.fetchCloudKitDailySnapshots(localDay: localDay)
      }
      #endif

      return []
    }

    #if DEBUG
    AsyncFunction("runCloudKitIntegrationTest") { (runId: String) async -> [String: Any] in
      #if canImport(CloudKit)
      if #available(iOS 15.0, *) {
        return await self.runCloudKitIntegrationTest(runId: runId)
      }
      #endif

      return [
        "accountAvailable": false,
        "encryptedRoundTrip": false,
        "queryWorked": false,
        "upsertWorked": false,
        "cleanupWorked": false,
        "errorCode": "unavailable"
      ]
    }
    #endif
  }

  private func authorizationStatusString() -> String {
    #if canImport(FamilyControls)
    if #available(iOS 26.4, *) {
      switch AuthorizationCenter.shared.authorizationStatus {
      case .approvedWithDataAccess:
        return "authorized"
      case .approved:
        return "authorizedLimited"
      case .denied:
        return "denied"
      case .notDetermined:
        return "notDetermined"
      @unknown default:
        return "unavailable"
      }
    }

    if #available(iOS 15.0, *) {
      switch AuthorizationCenter.shared.authorizationStatus {
      case .approved:
        return "authorizedLimited"
      case .denied:
        return "denied"
      case .notDetermined:
        return "notDetermined"
      case .approvedWithDataAccess:
        return "authorized"
      @unknown default:
        return "unavailable"
      }
    }
    #endif

    return "unavailable"
  }

  #if canImport(DeviceActivity) && canImport(FamilyControls) && canImport(ManagedSettings)
  @available(iOS 26.4, *)
  private func deviceActivityUsage(startMs: Double, endMs: Double) async throws -> [[String: Any]] {
    let start = Date(timeIntervalSince1970: startMs / 1000.0)
    let end = Date(timeIntervalSince1970: endMs / 1000.0)
    guard end > start else {
      return []
    }

    var durationByBundleIdentifier: [String: TimeInterval] = [:]
    var durationBySourceByBundleIdentifier: [String: [String: TimeInterval]] = [:]
    var identifierByBundleIdentifier: [String: String] = [:]
    var displayNameByBundleIdentifier: [String: String] = [:]
    var durationByDomain: [String: TimeInterval] = [:]
    let filter = DeviceActivityFilter(
      segment: .daily(during: DateInterval(start: start, end: end))
    )

    for try await data in DeviceActivityData.activityData(filteredBy: filter, using: .live) {
      let source = self.deviceModelString(data.device.model) == "Mac" ? "mac" : "mobile"
      for await segment in data.activitySegments {
        for await category in segment.categories {
          for await application in category.applications {
            guard let bundleIdentifier = application.application.bundleIdentifier,
                  application.totalActivityDuration > 0 else {
              continue
            }

            let normalizedBundleIdentifier = bundleIdentifier.lowercased()
            durationByBundleIdentifier[normalizedBundleIdentifier, default: 0] += application.totalActivityDuration
            var sourceDurations = durationBySourceByBundleIdentifier[normalizedBundleIdentifier] ?? [:]
            sourceDurations[source, default: 0] += application.totalActivityDuration
            durationBySourceByBundleIdentifier[normalizedBundleIdentifier] = sourceDurations
            if identifierByBundleIdentifier[normalizedBundleIdentifier] == nil {
              identifierByBundleIdentifier[normalizedBundleIdentifier] = bundleIdentifier
            }
            if let displayName = application.application.localizedDisplayName, !displayName.isEmpty {
              displayNameByBundleIdentifier[normalizedBundleIdentifier] = displayName
            }
          }

          for await webDomain in category.webDomains {
            guard let domain = webDomain.webDomain.domain,
                  webDomain.totalActivityDuration > 0 else {
              continue
            }

            durationByDomain[self.normalizedDomain(domain), default: 0] += webDomain.totalActivityDuration
          }
        }
      }
    }

    var summaries: [[String: Any]] = []

    for (normalizedBundleIdentifier, durationSeconds) in durationByBundleIdentifier where durationSeconds > 0 {
      let identifier = identifierByBundleIdentifier[normalizedBundleIdentifier] ?? normalizedBundleIdentifier
      let displayName = displayNameByBundleIdentifier[normalizedBundleIdentifier] ?? identifier
      let rawMilliseconds = durationSeconds * 1000.0
      let sourceMinutes = (durationBySourceByBundleIdentifier[normalizedBundleIdentifier] ?? [:])
        .mapValues { duration in duration / 60.0 }
      summaries.append([
        "targetId": "app:ios:\(normalizedBundleIdentifier)",
        "identifier": identifier,
        "type": "app",
        "name": displayName,
        "displayName": displayName,
        "minutes": Int((rawMilliseconds / 60000.0).rounded()),
        "source": "device",
        "rawMilliseconds": rawMilliseconds,
        "sourceMinutes": sourceMinutes
      ])
    }

    for (domain, durationSeconds) in durationByDomain where durationSeconds > 0 {
      let rawMilliseconds = durationSeconds * 1000.0
      summaries.append([
        "targetId": "web:\(domain)",
        "identifier": domain,
        "domain": domain,
        "type": "website",
        "name": domain,
        "displayName": domain,
        "minutes": Int((rawMilliseconds / 60000.0).rounded()),
        "source": "website",
        "rawMilliseconds": rawMilliseconds,
        "sourceMinutes": ["web": durationSeconds / 60.0]
      ])
    }

    return summaries.sorted { left, right in
      let leftDuration = left["rawMilliseconds"] as? Double ?? 0
      let rightDuration = right["rawMilliseconds"] as? Double ?? 0
      if leftDuration != rightDuration {
        return leftDuration > rightDuration
      }

      let leftTargetId = left["targetId"] as? String ?? ""
      let rightTargetId = right["targetId"] as? String ?? ""
      return leftTargetId < rightTargetId
    }
  }

  @available(iOS 26.4, *)
  private func detailedDeviceActivityUsage(startMs: Double, endMs: Double) async throws -> [[String: Any]] {
    let start = Date(timeIntervalSince1970: startMs / 1000.0)
    let end = Date(timeIntervalSince1970: endMs / 1000.0)
    guard end > start else {
      return []
    }

    var records: [[String: Any]] = []
    let filter = DeviceActivityFilter(
      segment: .hourly(during: DateInterval(start: start, end: end))
    )

    for try await data in DeviceActivityData.activityData(filteredBy: filter, using: .live) {
      let deviceName = data.device.name
      let deviceModel = self.deviceModelString(data.device.model)

      for await segment in data.activitySegments {
        let segmentStartMs = self.dateMilliseconds(segment.dateInterval.start)
        let segmentEndMs = self.dateMilliseconds(segment.dateInterval.end)

        for await category in segment.categories {
          let categoryName = category.category.localizedDisplayName

          for await application in category.applications {
            guard let bundleIdentifier = application.application.bundleIdentifier?.lowercased(), application.totalActivityDuration > 0 else {
              continue
            }

            var record = self.detailRecord(
              kind: "application",
              identifier: bundleIdentifier,
              displayName: application.application.localizedDisplayName,
              category: categoryName,
              deviceName: deviceName,
              deviceModel: deviceModel,
              startMs: segmentStartMs,
              endMs: segmentEndMs,
              durationSeconds: application.totalActivityDuration
            )
            record["pickups"] = application.numberOfPickups
            record["notifications"] = application.numberOfNotifications
            records.append(record)
          }

          for await webDomain in category.webDomains {
            guard let domain = webDomain.webDomain.domain, webDomain.totalActivityDuration > 0 else {
              continue
            }

            records.append(self.detailRecord(
              kind: "webDomain",
              identifier: self.normalizedDomain(domain),
              displayName: self.normalizedDomain(domain),
              category: categoryName,
              deviceName: deviceName,
              deviceModel: deviceModel,
              startMs: segmentStartMs,
              endMs: segmentEndMs,
              durationSeconds: webDomain.totalActivityDuration
            ))
          }
        }
      }
    }

    return records.sorted { left, right in
      let leftStart = left["startMs"] as? Double ?? 0
      let rightStart = right["startMs"] as? Double ?? 0
      if leftStart != rightStart {
        return leftStart < rightStart
      }

      let leftDuration = left["durationMs"] as? Double ?? 0
      let rightDuration = right["durationMs"] as? Double ?? 0
      return leftDuration > rightDuration
    }
  }

  @available(iOS 26.4, *)
  private func detailRecord(
    kind: String,
    identifier: String,
    displayName: String?,
    category: String?,
    deviceName: String?,
    deviceModel: String,
    startMs: Double,
    endMs: Double,
    durationSeconds: TimeInterval
  ) -> [String: Any] {
    let durationMs = durationSeconds * 1000.0
    var record: [String: Any] = [
      "kind": kind,
      "identifier": identifier,
      "deviceModel": deviceModel,
      "startMs": startMs,
      "endMs": endMs,
      "durationMs": durationMs,
      "minutes": Int((durationMs / 60000.0).rounded())
    ]

    if let displayName, !displayName.isEmpty {
      record["displayName"] = displayName
    }
    if let category, !category.isEmpty {
      record["category"] = category
    }
    if let deviceName, !deviceName.isEmpty {
      record["deviceName"] = deviceName
    }

    return record
  }

  private func dateMilliseconds(_ date: Date) -> Double {
    return date.timeIntervalSince1970 * 1000.0
  }

  @available(iOS 26.4, *)
  private func deviceModelString(_ model: DeviceActivityData.Device.Model) -> String {
    switch model {
    case .iPhone:
      return "iPhone"
    case .iPod:
      return "iPod"
    case .iPad:
      return "iPad"
    case .mac:
      return "Mac"
    @unknown default:
      return "Unknown"
    }
  }
  #endif

  #if canImport(CloudKit)
  @available(iOS 15.0, *)
  private func cloudKitAccountStatusString() async throws -> String {
    let status = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CKAccountStatus, Error>) in
      CKContainer(identifier: self.cloudKitContainerIdentifier()).accountStatus { status, error in
        if let error {
          continuation.resume(throwing: error)
        } else {
          continuation.resume(returning: status)
        }
      }
    }

    switch status {
    case .available:
      return "available"
    case .couldNotDetermine:
      return "couldNotDetermine"
    case .noAccount:
      return "noAccount"
    case .restricted:
      return "restricted"
    case .temporarilyUnavailable:
      return "temporarilyUnavailable"
    @unknown default:
      return "unknown"
    }
  }

  @available(iOS 15.0, *)
  private func pushCloudKitDailySnapshot(
    localDay: String,
    sourceDeviceId: String,
    sourcePlatform: String,
    payloadJson: String
  ) async throws -> [String: Any] {
    let database = CKContainer(identifier: self.cloudKitContainerIdentifier()).privateCloudDatabase
    let zoneID = self.cloudKitZoneID()
    try await self.ensureCloudKitZone(database: database, zoneID: zoneID)

    let recordName = self.cloudKitRecordName(localDay: localDay, sourceDeviceId: sourceDeviceId)
    let recordID = CKRecord.ID(recordName: recordName, zoneID: zoneID)
    let record = (try? await database.record(for: recordID)) ?? CKRecord(recordType: "TimeMdDailyUsageSnapshot", recordID: recordID)
    let payloadData = Data(payloadJson.utf8)

    record["schema"] = "tech.isolated.timemd.cloudkit.daily-usage.v1" as CKRecordValue
    record["schemaVersion"] = 1 as CKRecordValue
    record["localDay"] = localDay as CKRecordValue
    record["sourceDeviceId"] = sourceDeviceId as CKRecordValue
    record["sourcePlatform"] = sourcePlatform as CKRecordValue
    record["generatedAt"] = Date() as CKRecordValue
    record.encryptedValues["payloadJSON"] = payloadData as NSData

    let saved = try await database.save(record)
    return [
      "ok": true,
      "recordName": saved.recordID.recordName,
      "localDay": localDay,
      "modifiedAtMs": (saved.modificationDate ?? Date()).timeIntervalSince1970 * 1000.0
    ]
  }

  @available(iOS 15.0, *)
  private func fetchCloudKitDailySnapshots(localDay: String) async throws -> [[String: Any]] {
    let database = CKContainer(identifier: self.cloudKitContainerIdentifier()).privateCloudDatabase
    let zoneID = self.cloudKitZoneID()
    try await self.ensureCloudKitZone(database: database, zoneID: zoneID)

    let query = CKQuery(
      recordType: "TimeMdDailyUsageSnapshot",
      predicate: NSPredicate(format: "localDay == %@", localDay)
    )
    let result = try await database.records(matching: query, inZoneWith: zoneID, desiredKeys: nil, resultsLimit: 200)

    return result.matchResults.compactMap { _, recordResult in
      guard case .success(let record) = recordResult else {
        return nil
      }

      let payloadData: Data?
      if let data = record.encryptedValues["payloadJSON"] as? Data {
        payloadData = data
      } else if let data = record.encryptedValues["payloadJSON"] as? NSData {
        payloadData = data as Data
      } else {
        payloadData = nil
      }

      guard let payloadData, let payloadJson = String(data: payloadData, encoding: .utf8) else {
        return nil
      }

      return [
        "recordName": record.recordID.recordName,
        "modifiedAtMs": (record.modificationDate ?? Date()).timeIntervalSince1970 * 1000.0,
        "payloadJson": payloadJson
      ]
    }
  }

  #if DEBUG
  @available(iOS 15.0, *)
  private func runCloudKitIntegrationTest(runId: String) async -> [String: Any] {
    var result: [String: Any] = [
      "accountAvailable": false,
      "encryptedRoundTrip": false,
      "queryWorked": false,
      "upsertWorked": false,
      "cleanupWorked": false
    ]

    do {
      let accountStatus = try await self.cloudKitAccountStatusString()
      guard accountStatus == "available" else {
        result["errorCode"] = "accountUnavailable"
        return result
      }
      result["accountAvailable"] = true
    } catch {
      result["errorCode"] = self.cloudKitIntegrationErrorCode(error)
      return result
    }

    let database = CKContainer(identifier: self.cloudKitContainerIdentifier()).privateCloudDatabase
    let zoneID = self.cloudKitZoneID()
    let runComponent = self.sanitizeCloudKitRecordNameComponent(runId)
    let recordID = CKRecord.ID(recordName: "integration_\(runComponent)", zoneID: zoneID)
    let localDay = "integration-\(runComponent)"
    let firstPayload = Data("{\"integration\":true,\"revision\":1}".utf8)
    let secondPayload = Data("{\"integration\":true,\"revision\":2}".utf8)

    do {
      try await self.ensureCloudKitZone(database: database, zoneID: zoneID)

      let record = (try? await database.record(for: recordID))
        ?? CKRecord(recordType: "TimeMdDailyUsageSnapshot", recordID: recordID)
      record["schema"] = "tech.isolated.timemd.cloudkit.daily-usage.v1" as CKRecordValue
      record["schemaVersion"] = 1 as CKRecordValue
      record["localDay"] = localDay as CKRecordValue
      record["sourceDeviceId"] = "integration-\(runComponent)" as CKRecordValue
      record["sourcePlatform"] = "integration" as CKRecordValue
      record["generatedAt"] = Date() as CKRecordValue
      record.encryptedValues["payloadJSON"] = firstPayload as NSData

      let saved = try await database.save(record)
      let fetched = try await database.record(for: saved.recordID)
      result["encryptedRoundTrip"] = self.cloudKitEncryptedPayload(from: fetched) == firstPayload

      result["queryWorked"] = try await self.cloudKitQueryFindsIntegrationRecord(
        database: database,
        zoneID: zoneID,
        localDay: localDay,
        recordID: recordID
      )

      fetched.encryptedValues["payloadJSON"] = secondPayload as NSData
      let updated = try await database.save(fetched)
      let refetched = try await database.record(for: updated.recordID)
      result["upsertWorked"] = updated.recordID == recordID
        && self.cloudKitEncryptedPayload(from: refetched) == secondPayload
    } catch {
      result["errorCode"] = self.cloudKitIntegrationErrorCode(error)
    }

    do {
      _ = try await database.deleteRecord(withID: recordID)
      result["cleanupWorked"] = true
    } catch let error as CKError where error.code == .unknownItem {
      result["cleanupWorked"] = true
    } catch {
      if result["errorCode"] == nil {
        result["errorCode"] = self.cloudKitIntegrationErrorCode(error)
      }
    }

    return result
  }

  @available(iOS 15.0, *)
  private func cloudKitEncryptedPayload(from record: CKRecord) -> Data? {
    if let data = record.encryptedValues["payloadJSON"] as? Data {
      return data
    }
    if let data = record.encryptedValues["payloadJSON"] as? NSData {
      return data as Data
    }
    return nil
  }

  @available(iOS 15.0, *)
  private func cloudKitQueryFindsIntegrationRecord(
    database: CKDatabase,
    zoneID: CKRecordZone.ID,
    localDay: String,
    recordID: CKRecord.ID
  ) async throws -> Bool {
    let query = CKQuery(
      recordType: "TimeMdDailyUsageSnapshot",
      predicate: NSPredicate(format: "localDay == %@", localDay)
    )

    for attempt in 0..<5 {
      let firstPage = try await database.records(
        matching: query,
        inZoneWith: zoneID,
        desiredKeys: [],
        resultsLimit: 200
      )
      if self.cloudKitMatchResults(firstPage.matchResults, contain: recordID) {
        return true
      }

      var cursor = firstPage.queryCursor
      while let currentCursor = cursor {
        let nextPage = try await database.records(
          continuingMatchFrom: currentCursor,
          desiredKeys: [],
          resultsLimit: 200
        )
        if self.cloudKitMatchResults(nextPage.matchResults, contain: recordID) {
          return true
        }
        cursor = nextPage.queryCursor
      }

      if attempt < 4 {
        try await Task<Never, Never>.sleep(nanoseconds: UInt64(attempt + 1) * 500_000_000)
      }
    }

    return false
  }

  private func cloudKitMatchResults(
    _ matchResults: [(CKRecord.ID, Result<CKRecord, Error>)],
    contain recordID: CKRecord.ID
  ) -> Bool {
    return matchResults.contains { candidateID, candidateResult in
      guard candidateID == recordID, case .success = candidateResult else {
        return false
      }
      return true
    }
  }

  private func cloudKitIntegrationErrorCode(_ error: Error) -> String {
    guard let cloudKitError = error as? CKError else {
      return "unknownError"
    }
    return "cloudKit-\(cloudKitError.code.rawValue)"
  }
  #endif

  @available(iOS 15.0, *)
  private func ensureCloudKitZone(database: CKDatabase, zoneID: CKRecordZone.ID) async throws {
    _ = try await database.save(CKRecordZone(zoneID: zoneID))
  }

  @available(iOS 15.0, *)
  private func cloudKitZoneID() -> CKRecordZone.ID {
    CKRecordZone.ID(zoneName: "TimeMdSync", ownerName: CKCurrentUserDefaultName)
  }

  private func cloudKitContainerIdentifier() -> String {
    return "iCloud.com.bontecou.time.md"
  }

  private func cloudKitRecordName(localDay: String, sourceDeviceId: String) -> String {
    return "daily_\(localDay)_\(sanitizeCloudKitRecordNameComponent(sourceDeviceId))"
  }

  private func sanitizeCloudKitRecordNameComponent(_ value: String) -> String {
    let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
    return String(value.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }).prefix(160).description
  }
  #endif

  private func stringArray(_ value: Any?) -> [String] {
    return (value as? [String]) ?? []
  }

  private func normalizedDomain(_ value: String) -> String {
    let lowercased = value.lowercased()
    if lowercased.hasPrefix("www.") {
      return String(lowercased.dropFirst(4))
    }
    return lowercased
  }
}
