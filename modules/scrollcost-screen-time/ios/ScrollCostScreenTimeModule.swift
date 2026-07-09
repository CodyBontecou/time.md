import ExpoModulesCore
import Foundation
import UIKit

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

    AsyncFunction("getDailyUsage") { (startMs: Double, endMs: Double, targets: [[String: Any]]) async throws -> [[String: Any]] in
      #if canImport(DeviceActivity) && canImport(FamilyControls) && canImport(ManagedSettings)
      if #available(iOS 26.4, *) {
        guard AuthorizationCenter.shared.authorizationStatus == .approvedWithDataAccess else {
          return []
        }

        return try await self.deviceActivityUsage(startMs: startMs, endMs: endMs, targets: targets)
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

    AsyncFunction("scheduleDailyDigest") { (hour: Double, minute: Double, hourlyValue: Double, currencySymbol: String, targets: [[String: Any]]) -> Bool in
      // Dynamic end-of-day iOS notifications require a DeviceActivityMonitor extension.
      // The React Native app still falls back to Expo's local notification scheduler.
      return false
    }

    AsyncFunction("cancelDailyDigest") { () in
      return
    }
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
  private func deviceActivityUsage(startMs: Double, endMs: Double, targets: [[String: Any]]) async throws -> [[String: Any]] {
    let start = Date(timeIntervalSince1970: startMs / 1000.0)
    let end = Date(timeIntervalSince1970: endMs / 1000.0)
    guard end > start else {
      return []
    }

    var durationByBundleIdentifier: [String: TimeInterval] = [:]
    var durationByDomain: [String: TimeInterval] = [:]
    let filter = DeviceActivityFilter(
      segment: .daily(during: DateInterval(start: start, end: end)),
      devices: .all
    )

    for try await data in DeviceActivityData.activityData(filteredBy: filter, using: .live) {
      for await segment in data.activitySegments {
        for await category in segment.categories {
          for await application in category.applications {
            if let bundleIdentifier = application.application.bundleIdentifier?.lowercased() {
              durationByBundleIdentifier[bundleIdentifier, default: 0] += application.totalActivityDuration
            }
          }

          for await webDomain in category.webDomains {
            if let domain = webDomain.webDomain.domain {
              durationByDomain[self.normalizedDomain(domain), default: 0] += webDomain.totalActivityDuration
            }
          }
        }
      }
    }

    return targets.compactMap { target in
      guard let targetId = target["id"] as? String else {
        return nil
      }

      let bundleIdentifiers = (
        self.stringArray(target["iosBundleIdentifiers"]) +
        self.stringArray(target["macosBundleIdentifiers"])
      ).map { $0.lowercased() }
      let domains = self.stringArray(target["domains"]).map { self.normalizedDomain($0) }
      let appSeconds = bundleIdentifiers.reduce(0.0) { total, bundleIdentifier in
        total + (durationByBundleIdentifier[bundleIdentifier] ?? 0)
      }
      let domainSeconds = domains.reduce(0.0) { total, domain in
        total + (durationByDomain[domain] ?? 0)
      }
      let rawMilliseconds = (appSeconds + domainSeconds) * 1000.0
      let minutes = Int((rawMilliseconds / 60000.0).rounded())

      return [
        "targetId": targetId,
        "minutes": minutes,
        "source": domainSeconds > appSeconds ? "website" : "device",
        "rawMilliseconds": rawMilliseconds
      ]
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
      segment: .hourly(during: DateInterval(start: start, end: end)),
      devices: .all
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
