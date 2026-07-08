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
      devices: nil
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
            if let domain = webDomain.webDomain.domain?.lowercased() {
              durationByDomain[domain, default: 0] += webDomain.totalActivityDuration
            }
          }
        }
      }
    }

    return targets.compactMap { target in
      guard let targetId = target["id"] as? String else {
        return nil
      }

      let bundleIdentifiers = self.stringArray(target["iosBundleIdentifiers"]).map { $0.lowercased() }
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
