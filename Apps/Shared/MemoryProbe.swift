import Foundation
#if os(iOS)
import os
#endif

/// Answers one open question: does Argon2id (64 MiB) fit in the iOS AutoFill extension's memory budget?
/// While the extension unlocks with the master password it watches how much memory iOS still lets it use and keeps the
/// lowest value; if iOS kills it mid-unlock, the "started" marker is never cleared. Settings › AutoFill shows the result.
/// Only numbers are stored (no vault data). iOS only; elsewhere every call does nothing.
enum MemoryProbe {
    struct Result: Codable, Equatable {
        var lowestHeadroomMiB: Int
        var at: Date
    }

    private static let startedKey = "afUnlockStarted"
    private static let resultKey = "afUnlockMemory"

    enum Outcome: Equatable {
        case notRun
        case fine(headroomMiB: Int, Date)
        case tight(headroomMiB: Int, Date)   // finished, but iOS had very little left
        case killed(Date)                    // started and never finished: very likely killed for memory
    }

    /// Below this, a slightly bigger vault or an older phone could tip it over.
    static let tightMiB = 20

    static var outcome: Outcome {
        let d = AppConfig.defaults
        if let started = d.object(forKey: startedKey) as? Date { return .killed(started) }
        guard let data = d.data(forKey: resultKey), let r = try? JSONDecoder().decode(Result.self, from: data) else { return .notRun }
        return r.lowestHeadroomMiB < tightMiB ? .tight(headroomMiB: r.lowestHeadroomMiB, r.at) : .fine(headroomMiB: r.lowestHeadroomMiB, r.at)
    }

    /// Runs `work` and, in the AutoFill extension on iPhone, records the memory headroom while it ran.
    static func measure<T: Sendable>(inExtension: Bool, _ work: @Sendable @escaping () throws -> T) async throws -> T {
        #if os(iOS)
        guard inExtension else { return try await Task.detached(priority: .userInitiated, operation: work).value }
        AppConfig.defaults.set(Date(), forKey: startedKey)
        let lowest = LowestHeadroom()
        let sampler = Task.detached(priority: .utility) {
            while !Task.isCancelled {
                lowest.note(Int(os_proc_available_memory() / (1 << 20)))
                try? await Task.sleep(for: .milliseconds(15))
            }
        }
        defer { sampler.cancel() }
        let value = try await Task.detached(priority: .userInitiated, operation: work).value
        lowest.note(Int(os_proc_available_memory() / (1 << 20)))
        if let low = lowest.value, let data = try? JSONEncoder().encode(Result(lowestHeadroomMiB: low, at: Date())) {
            AppConfig.defaults.set(data, forKey: resultKey)
        }
        AppConfig.defaults.removeObject(forKey: startedKey)
        return value
        #else
        return try await Task.detached(priority: .userInitiated, operation: work).value
        #endif
    }
}

#if os(iOS)
private final class LowestHeadroom: @unchecked Sendable {
    private let lock = NSLock()
    private var low: Int?
    func note(_ mib: Int) { lock.lock(); low = min(low ?? mib, mib); lock.unlock() }
    var value: Int? { lock.lock(); defer { lock.unlock() }; return low }
}
#endif
