import AppKit
import Foundation

struct Config {
  let apiUrl: URL
  let syncToken: String
  let deviceId: String
  let syncInterval: TimeInterval

  private struct FileConfig: Codable {
    var apiUrl: String?
    var syncToken: String?
    var deviceId: String?
    var syncInterval: Double?
  }

  static func load() -> Config? {
    let environment = ProcessInfo.processInfo.environment
    let fileConfig = loadFileConfig()
    let rawApiUrl = argument("--api-url") ?? environment["SCROLLCOST_API_URL"] ?? environment["SCROLLCOST_API_BASE"] ?? fileConfig?.apiUrl
    let syncToken = argument("--token") ?? environment["SCROLLCOST_SYNC_TOKEN"] ?? environment["SCROLLCOST_DEVICE_TOKEN"] ?? fileConfig?.syncToken
    let rawInterval = argument("--sync-interval") ?? environment["SCROLLCOST_SYNC_INTERVAL"] ?? fileConfig?.syncInterval.map { String($0) } ?? "300"
    let interval = TimeInterval(rawInterval) ?? 300

    guard let rawApiUrl, let apiUrl = URL(string: rawApiUrl.trimmingCharacters(in: .whitespacesAndNewlines)), let syncToken, !syncToken.isEmpty else {
      return nil
    }

    return Config(
      apiUrl: apiUrl,
      syncToken: syncToken,
      deviceId: configuredDeviceId(fileConfig?.deviceId),
      syncInterval: max(60, interval)
    )
  }

  static func printUsage() {
    print("""
    ScrollCostMacTracker

    Usage:
      swift run ScrollCostMacTracker --api-url https://scrollcost-api.example.workers.dev --token <sync-token>

    Environment variables are also supported:
      SCROLLCOST_API_URL
      SCROLLCOST_SYNC_TOKEN
      SCROLLCOST_SYNC_INTERVAL=300

    Or install the launch agent with:
      clients/macos-tracker/install-launch-agent.sh <worker-url> <sync-token>
    """)
  }

  private static func argument(_ name: String) -> String? {
    let arguments = CommandLine.arguments
    guard let index = arguments.firstIndex(of: name) else { return nil }
    let valueIndex = arguments.index(after: index)
    guard arguments.indices.contains(valueIndex) else { return nil }
    return arguments[valueIndex]
  }

  private static func loadFileConfig() -> FileConfig? {
    let configURL = applicationSupportDirectory().appendingPathComponent("config.json")
    guard let data = try? Data(contentsOf: configURL) else { return nil }
    return try? JSONDecoder().decode(FileConfig.self, from: data)
  }

  private static func configuredDeviceId(_ fileDeviceId: String?) -> String {
    if let explicit = argument("--device-id"), !explicit.isEmpty {
      return explicit
    }
    if let fileDeviceId, !fileDeviceId.isEmpty {
      return fileDeviceId
    }

    let key = "ScrollCostMacTracker.deviceId"
    if let existing = UserDefaults.standard.string(forKey: key), !existing.isEmpty {
      return existing
    }

    let generated = "macos:\(UUID().uuidString.lowercased())"
    UserDefaults.standard.set(generated, forKey: key)
    return generated
  }
}

func applicationSupportDirectory() -> URL {
  let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
    .appendingPathComponent("ScrollCostMacTracker", isDirectory: true)
  try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
  return base
}

struct UsageTotal: Codable {
  var targetId: String
  var targetType: String
  var targetName: String
  var durationMs: Int
  var bundleIdentifier: String?
  var domain: String?
}

struct UsageDescriptor {
  var targetId: String
  var targetType: String
  var targetName: String
  var bundleIdentifier: String?
}

struct TargetRule {
  var targetId: String
  var targetType: String
  var targetName: String
  var bundleIdentifiers: Set<String>
}

let knownTargetRules: [TargetRule] = [
  TargetRule(targetId: "reddit", targetType: "app", targetName: "Reddit", bundleIdentifiers: ["com.reddit.Reddit"]),
  TargetRule(targetId: "instagram", targetType: "app", targetName: "Instagram", bundleIdentifiers: ["com.burbn.instagram"]),
  TargetRule(targetId: "tiktok", targetType: "app", targetName: "TikTok", bundleIdentifiers: ["com.zhiliaoapp.musically", "com.ss.iphone.ugc.Ame"]),
  TargetRule(targetId: "facebook", targetType: "app", targetName: "Facebook", bundleIdentifiers: ["com.facebook.Facebook"]),
  TargetRule(targetId: "whatsapp", targetType: "app", targetName: "WhatsApp", bundleIdentifiers: ["net.whatsapp.WhatsApp", "net.whatsapp.WhatsAppSMB"]),
  TargetRule(targetId: "youtube", targetType: "app", targetName: "YouTube", bundleIdentifiers: ["com.google.ios.youtube"]),
  TargetRule(targetId: "x", targetType: "app", targetName: "X", bundleIdentifiers: ["com.atebits.Tweetie2"])
]

final class UsageStore {
  private struct Payload: Codable {
    var dailyTotals: [String: [String: UsageTotal]] = [:]
  }

  private let fileURL: URL
  private var payload = Payload()

  init() {
    fileURL = applicationSupportDirectory().appendingPathComponent("usage.json")
    load()
  }

  func add(_ descriptor: UsageDescriptor, durationMs: Int, date: Date = Date()) {
    let dateKey = localDateKey(date)
    var day = payload.dailyTotals[dateKey] ?? [:]
    var current = day[descriptor.targetId] ?? UsageTotal(
      targetId: descriptor.targetId,
      targetType: descriptor.targetType,
      targetName: descriptor.targetName,
      durationMs: 0,
      bundleIdentifier: descriptor.bundleIdentifier,
      domain: nil
    )

    current.durationMs += durationMs
    current.targetName = descriptor.targetName
    current.bundleIdentifier = descriptor.bundleIdentifier ?? current.bundleIdentifier
    day[descriptor.targetId] = current
    payload.dailyTotals[dateKey] = day
    save()
  }

  func entries(for dateKey: String) -> [UsageTotal] {
    return Array((payload.dailyTotals[dateKey] ?? [:]).values)
      .filter { $0.durationMs > 0 }
      .sorted { $0.durationMs > $1.durationMs }
  }

  private func load() {
    guard let data = try? Data(contentsOf: fileURL) else { return }
    payload = (try? JSONDecoder().decode(Payload.self, from: data)) ?? Payload()
  }

  private func save() {
    guard let data = try? JSONEncoder().encode(payload) else { return }
    try? data.write(to: fileURL, options: [.atomic])
  }
}

struct PushDailyUsageRequest: Codable {
  var deviceId: String
  var source: String
  var localDate: String
  var timezone: String
  var entries: [UsageTotal]
}

final class SyncClient {
  private let config: Config

  init(config: Config) {
    self.config = config
  }

  func push(dateKey: String, entries: [UsageTotal]) async throws {
    guard !entries.isEmpty else { return }

    let endpoint = config.apiUrl.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/v1/usage/daily"
    guard let url = URL(string: endpoint) else { throw SyncError.invalidURL }

    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue("Bearer \(config.syncToken)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONEncoder().encode(PushDailyUsageRequest(
      deviceId: config.deviceId,
      source: "macos",
      localDate: dateKey,
      timezone: TimeZone.current.identifier,
      entries: entries
    ))

    let (data, response) = try await URLSession.shared.data(for: request)
    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
      let message = String(data: data, encoding: .utf8) ?? "Unknown response"
      throw SyncError.server(message)
    }
  }
}

enum SyncError: Error, CustomStringConvertible {
  case invalidURL
  case server(String)

  var description: String {
    switch self {
    case .invalidURL:
      return "Invalid API URL"
    case .server(let message):
      return message
    }
  }
}

final class UsageTracker {
  private let config: Config
  private let store = UsageStore()
  private let syncClient: SyncClient
  private var currentDescriptor: UsageDescriptor?
  private var currentStartedAt: Date?
  private let maxSlice: TimeInterval = 5 * 60

  init(config: Config) {
    self.config = config
    syncClient = SyncClient(config: config)
  }

  func start() {
    print("ScrollCostMacTracker running as \(config.deviceId)")
    switchTo(NSWorkspace.shared.frontmostApplication)

    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification,
      object: nil,
      queue: .main
    ) { [weak self] notification in
      let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
      self?.switchTo(app)
    }

    Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
      self?.flushCurrent(continueCurrent: true)
    }

    Timer.scheduledTimer(withTimeInterval: config.syncInterval, repeats: true) { [weak self] _ in
      self?.syncToday()
    }

    syncToday()
  }

  private func switchTo(_ app: NSRunningApplication?) {
    flushCurrent(continueCurrent: false)
    guard let descriptor = descriptor(for: app) else { return }
    currentDescriptor = descriptor
    currentStartedAt = Date()
  }

  private func flushCurrent(continueCurrent: Bool) {
    guard let descriptor = currentDescriptor, let startedAt = currentStartedAt else { return }

    let now = Date()
    let duration = min(max(0, now.timeIntervalSince(startedAt)), maxSlice)
    if duration >= 1 {
      store.add(descriptor, durationMs: Int((duration * 1000).rounded()), date: now)
    }

    if continueCurrent {
      currentStartedAt = now
    } else {
      currentDescriptor = nil
      currentStartedAt = nil
    }
  }

  private func syncToday() {
    flushCurrent(continueCurrent: true)
    let dateKey = localDateKey(Date())
    let entries = store.entries(for: dateKey)
    guard !entries.isEmpty else { return }

    Task {
      do {
        try await syncClient.push(dateKey: dateKey, entries: entries)
        let totalMinutes = entries.reduce(0) { $0 + $1.durationMs } / 60000
        print("Synced \(entries.count) Mac app totals (\(totalMinutes)m) for \(dateKey)")
      } catch {
        print("ScrollCost sync failed: \(error)")
      }
    }
  }

  private func descriptor(for app: NSRunningApplication?) -> UsageDescriptor? {
    guard let app else { return nil }
    if app.processIdentifier == ProcessInfo.processInfo.processIdentifier { return nil }

    let bundleIdentifier = app.bundleIdentifier
    let appName = app.localizedName ?? bundleIdentifier ?? "Unknown App"

    if let bundleIdentifier, let rule = knownTargetRules.first(where: { $0.bundleIdentifiers.contains(bundleIdentifier) }) {
      return UsageDescriptor(
        targetId: rule.targetId,
        targetType: rule.targetType,
        targetName: rule.targetName,
        bundleIdentifier: bundleIdentifier
      )
    }

    let fallbackId = "macos:\(sanitizeIdentifier(bundleIdentifier ?? appName))"
    return UsageDescriptor(
      targetId: fallbackId,
      targetType: "app",
      targetName: appName,
      bundleIdentifier: bundleIdentifier
    )
  }
}

func localDateKey(_ date: Date) -> String {
  let formatter = DateFormatter()
  formatter.calendar = Calendar(identifier: .gregorian)
  formatter.locale = Locale(identifier: "en_US_POSIX")
  formatter.timeZone = TimeZone.current
  formatter.dateFormat = "yyyy-MM-dd"
  return formatter.string(from: date)
}

func sanitizeIdentifier(_ value: String) -> String {
  let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._:-")
  let scalars = value.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
  return String(scalars).prefix(120).description
}

guard let config = Config.load() else {
  Config.printUsage()
  exit(1)
}

let tracker = UsageTracker(config: config)
tracker.start()
RunLoop.main.run()
