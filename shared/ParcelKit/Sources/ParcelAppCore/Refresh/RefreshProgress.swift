import Foundation
import ParcelKit

/// One unit is one account (both directions) or one independently tracked parcel.
public struct RefreshProgress: Equatable, Sendable {
    public let activeAccountIDs: Set<String>
    /// Completed requests can still be waiting for the other accounts before the merge.
    public let reservedAccountIDs: Set<String>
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
        func accounts(_ work: Set<RefreshWork>) -> Set<String> {
            Set(work.compactMap {
                if case .account(let id) = $0 { return id }
                return nil
            })
        }
        return RefreshProgress(activeAccountIDs: accounts(active), reservedAccountIDs: accounts(reserved),
                               totalCount: total, completedCount: total - active.count)
    }
}

/// Kept in local state, independently for each account and each direction.
struct SyncCheckpoint: Codable, Equatable, Sendable {
    var lastFullAt: Date
    var language: String
    var updatedUntil: String?
    var endpoint: String?
    /// Smallest history window retained since the last full list. Zero means unlimited.
    var historyDays: Int = 0

    mutating func retainHistory(days: Int) {
        if days > 0 && (historyDays == 0 || days < historyDays) { historyDays = days }
    }

    func usable(at now: Date, days: Int) -> Bool {
        (historyDays == 0 || (days > 0 && days <= historyDays)) &&
            language == L10n.language.rawValue && (0..<86_400).contains(now.timeIntervalSince(lastFullAt))
    }
}

struct AccountRefreshPlan: Sendable {
    var incoming: SyncCheckpoint?
    var outgoing: SyncCheckpoint?
    var previous: [String: Parcel] = [:]
}
