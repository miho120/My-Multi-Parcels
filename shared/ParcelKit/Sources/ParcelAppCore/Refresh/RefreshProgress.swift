import Foundation
import ParcelKit

/// One unit is one account (both directions) or one independently tracked parcel.
public struct RefreshProgress: Equatable, Sendable {
    public let activeAccountIDs: Set<String>
    public let totalCount: Int
    public let completedCount: Int
}

enum RefreshWork: Hashable, Sendable {
    case account(String)
    case manual(String)
}

/// Account refreshes after sign-in and background browser work can overlap a list refresh.
/// Reserve each unit until the results are applied, even after its network request finishes.
struct RefreshActivity {
    private var reserved = Set<RefreshWork>()
    private var active = Set<RefreshWork>()
    private var total = 0

    func contains(_ work: RefreshWork) -> Bool { reserved.contains(work) }

    mutating func begin(_ tasks: [RefreshWork]) {
        for task in tasks where reserved.insert(task).inserted {
            active.insert(task)
            total += 1
        }
    }

    mutating func completed(_ task: RefreshWork) { active.remove(task) }

    mutating func end(_ tasks: [RefreshWork]) {
        reserved.subtract(tasks)
        active.subtract(tasks)
        if reserved.isEmpty { total = 0 }
    }

    var progress: RefreshProgress? {
        guard total > 0 else { return nil }
        let accounts = active.compactMap { work -> String? in
            if case .account(let id) = work { return id }
            return nil
        }
        return RefreshProgress(activeAccountIDs: Set(accounts), totalCount: total, completedCount: total - active.count)
    }
}

/// Kept in local state, independently for each account and each direction.
struct SyncCheckpoint: Codable, Equatable, Sendable {
    var lastFullAt: Date
    var language: String
    var updatedUntil: String?
    var endpoint: String?

    func usable(at now: Date) -> Bool {
        language == L10n.language.rawValue && (0..<86_400).contains(now.timeIntervalSince(lastFullAt))
    }
}

struct AccountRefreshPlan: Sendable {
    var incoming: SyncCheckpoint?
    var outgoing: SyncCheckpoint?
    var previous: [String: Parcel] = [:]
}
