import Foundation

/// Caps the number of feed fetches and site discovery probes that run at the same time.
public actor FeedFetchLimiter {

    // MARK: - Properties

    private enum Waiter {
        case unconditional(CheckedContinuation<Void, Never>)
        case cancelable(UUID, CheckedContinuation<Void, Error>)
    }

    private let limit: Int
    private var active = 0
    private var waiters: [Waiter] = []

    // MARK: - Initialization

    public init(limit: Int = FeedStore.parallelFetches) {
        precondition(limit > 0)
        self.limit = limit
    }

    // MARK: - Slots

    /// Waits for a slot and takes it. Pair each call with `release()`.
    public func acquire() async {
        if active < limit {
            active += 1
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(.unconditional(continuation))
        }
    }

    /// Frees one slot, or passes it to the next waiter.
    public func release() {
        if !waiters.isEmpty {
            switch waiters.removeFirst() {
            case .unconditional(let continuation):
                continuation.resume()
            case .cancelable(_, let continuation):
                continuation.resume()
            }
            return
        }
        precondition(active > 0)
        active -= 1
    }

    /// Runs `operation` while holding one slot.
    public func withSlot<T: Sendable>(_ operation: @Sendable () async -> T) async -> T {
        await acquire()
        defer { release() }
        return await operation()
    }

    /// Runs `operation` while holding one slot. If the task is cancelled while waiting for a slot,
    /// removes the waiter and throws `CancellationError` without taking a slot.
    public func withSlot<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
        try await acquireCancelable()
        defer { release() }
        try Task.checkCancellation()
        return try await operation()
    }

    // MARK: - Cancellation

    private func acquireCancelable() async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if active < limit {
                    active += 1
                    continuation.resume()
                    return
                }
                waiters.append(.cancelable(id, continuation))
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func cancel(_ id: UUID) {
        guard let index = waiters.firstIndex(where: {
            if case .cancelable(let waiterID, _) = $0 { return waiterID == id }
            return false
        }) else { return }
        if case .cancelable(_, let continuation) = waiters.remove(at: index) {
            continuation.resume(throwing: CancellationError())
        }
    }
}
