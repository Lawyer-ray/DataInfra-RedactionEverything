import Foundation

/// Batch execution engine (M6b): runs items through a caller-supplied processor,
/// persists checkpoints after each item (resume after crash), supports cancel and
/// retry-failed. Shared by the app and `redactctl batch`.
public final class BatchRunner: @unchecked Sendable {
    public typealias Processor = @Sendable (BatchItem) async -> BatchItem

    private let store: BatchStore
    private var cancelled = false
    private let lock = NSLock()

    public init(store: BatchStore = .shared) {
        self.store = store
    }

    public func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }

    public var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    /// Run all queued/processing items (resume semantics: done/failed items are skipped
    /// unless `retryFailed`). After each item the job is upserted to disk.
    @discardableResult
    public func run(job: BatchJob, retryFailed: Bool = false, processor: @escaping Processor) async -> BatchJob {
        var current = job
        current.cancelled = false
        lock.withLock { cancelled = false }
        store.upsert(current)
        // Honour a cancel flag set by another actor (App/CLI) between checkpoints.
        func storeCancelled() -> Bool {
            if Task.isCancelled || isCancelled { return true }
            return store.job(current.id)?.cancelled ?? false
        }
        let pending = current.items.enumerated().filter { _, item in
            if retryFailed { return item.stage == .failed || item.stage == .queued || item.stage == .processing }
            return item.stage == .queued || item.stage == .processing
        }
        for (idx, var item) in pending {
            if storeCancelled() {
                current.cancelled = true
                store.upsert(current)
                return current
            }
            item.stage = .processing
            item.startedAt = Date().timeIntervalSince1970
            item.error = nil
            current.items[idx] = item
            store.upsert(current)
            let updated = await processor(item)
            current.items[idx] = updated
            current.cancelled = storeCancelled()
            current.updatedAt = Date().timeIntervalSince1970
            store.upsert(current)
            if current.cancelled { return current }
        }
        return current
    }

    /// Re-run failed items only.
    public func retryFailed(job: BatchJob, processor: @escaping Processor) async -> BatchJob {
        await run(job: job, retryFailed: true, processor: processor)
    }
}
