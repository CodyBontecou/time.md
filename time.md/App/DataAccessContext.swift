import Foundation
import SwiftUI

/// Labels async work that is allowed to touch local data stores.
///
/// SwiftUI's `.task` is already lifecycle-aware, but this gives us a project-wide
/// audit trail: screen-initiated queries should run with `.screen(...)`; scheduled
/// exporters, trackers, and other intentional background jobs can opt into
/// `.background(...)`.
enum DataAccessScope: Sendable, Equatable, CustomStringConvertible {
    case screen(NavigationDestination)
    case background(String)

    var description: String {
        switch self {
        case .screen(let destination):
            return "screen:\(destination.rawValue)"
        case .background(let label):
            return "background:\(label)"
        }
    }
}

enum DataAccessContext {
    @TaskLocal static var currentScope: DataAccessScope?

    nonisolated private static let strictModeDefaultsKey = "timemdStrictDataAccess"
    nonisolated private static let unscopedWarningLock = NSLock()
    nonisolated(unsafe) private static var warnedUnscopedLabels: Set<String> = []

    nonisolated static func withScope<T>(
        _ scope: DataAccessScope,
        operation: () async throws -> T
    ) async rethrows -> T {
        try await $currentScope.withValue(scope) {
            try await operation()
        }
    }

    nonisolated static func withScopeIfNeeded<T>(
        _ defaultScope: DataAccessScope,
        operation: () async throws -> T
    ) async rethrows -> T {
        if currentScope != nil {
            return try await operation()
        }
        return try await withScope(defaultScope, operation: operation)
    }

    nonisolated static func traceQuery(_ label: String) {
        guard PerformanceTrace.isEnabled else { return }
        if let currentScope {
            PerformanceTrace.event("Data query \(label) scope=\(currentScope.description)")
        } else {
            PerformanceTrace.event("Data query \(label) scope=unscoped")
        }
    }

    nonisolated static func warnIfUnscopedQuery(
        _ label: String,
        file: StaticString = #fileID,
        line: UInt = #line
    ) {
        guard currentScope == nil else { return }

        let warning = "Unscoped data query \(label) at \(file):\(line). Wrap screen work in .onScreenTask(...) or intentional background work in DataAccessContext.withScope(.background(...))."

        unscopedWarningLock.lock()
        let shouldLog = warnedUnscopedLabels.insert(label).inserted
        unscopedWarningLock.unlock()

        if shouldLog {
            NSLog("[DataAccess] \(warning)")
            PerformanceTrace.event("WARNING \(warning)")
        }

        if UserDefaults.standard.bool(forKey: strictModeDefaultsKey) {
            assertionFailure(warning, file: file, line: line)
        }
    }
}

private struct OnScreenTaskModifier<ID: Equatable>: ViewModifier {
    let destination: NavigationDestination
    let id: ID
    let priority: TaskPriority
    let action: @Sendable () async -> Void

    func body(content: Content) -> some View {
        content.task(id: id, priority: priority) {
            await DataAccessContext.withScope(.screen(destination)) {
                await action()
            }
        }
    }
}

extension View {
    /// Runs async work only while this view is mounted, and tags any child data
    /// access with the visible navigation destination for tracing/auditing.
    func onScreenTask<ID: Equatable>(
        _ destination: NavigationDestination,
        id: ID,
        priority: TaskPriority = .userInitiated,
        _ action: @escaping @Sendable () async -> Void
    ) -> some View {
        modifier(OnScreenTaskModifier(destination: destination, id: id, priority: priority, action: action))
    }

    /// Use for one-shot screen loads that do not need an explicit reload key.
    func onScreenTask(
        _ destination: NavigationDestination,
        priority: TaskPriority = .userInitiated,
        _ action: @escaping @Sendable () async -> Void
    ) -> some View {
        onScreenTask(destination, id: true, priority: priority, action)
    }
}
