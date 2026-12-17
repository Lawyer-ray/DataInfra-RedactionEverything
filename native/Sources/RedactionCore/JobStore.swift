import Foundation

/// Batch jobs + persistence (M6b): local JSON job store under
/// `~/Library/Application Support/RedactionEverything/jobs.json`.
/// A job holds an ordered list of files with per-item stage
/// (queued / processing / review / done / failed) and a checkpoint so the
/// batch can resume after quit/crash.
public struct BatchItem: Codable, Equatable, Sendable, Identifiable {
    public enum Stage: String, Codable, Sendable { case queued, processing, review, done, failed }
    public var id: UUID
    public var path: String
    public var name: String
    public var stage: Stage
    public var exists: Bool
    public var error: String?
    public var entityCount: Int
    public var redactedCount: Int
    public var outputPath: String?
    public var startedAt: Double?
    public var finishedAt: Double?

    public init(id: UUID = UUID(), path: String, name: String, stage: Stage = .queued,
                exists: Bool = true, error: String? = nil, entityCount: Int = 0,
                redactedCount: Int = 0, outputPath: String? = nil,
                startedAt: Double? = nil, finishedAt: Double? = nil) {
        self.id = id; self.path = path; self.name = name; self.stage = stage
        self.exists = exists; self.error = error; self.entityCount = entityCount
        self.redactedCount = redactedCount; self.outputPath = outputPath
        self.startedAt = startedAt; self.finishedAt = finishedAt
    }
}

public struct BatchJob: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var mode: String         // replacement mode
    public var createdAt: Double
    public var updatedAt: Double
    public var items: [BatchItem]
    public var cancelled: Bool

    public init(id: UUID = UUID(), name: String, mode: String = "smart",
                createdAt: Double = Date().timeIntervalSince1970,
                updatedAt: Double = Date().timeIntervalSince1970,
                items: [BatchItem] = [], cancelled: Bool = false) {
        self.id = id; self.name = name; self.mode = mode
        self.createdAt = createdAt; self.updatedAt = updatedAt
        self.items = items; self.cancelled = cancelled
    }

    public var doneCount: Int { items.filter { $0.stage == .done }.count }
    public var failedCount: Int { items.filter { $0.stage == .failed }.count }
    public var reviewCount: Int { items.filter { $0.stage == .review }.count }
    public var pendingCount: Int { items.filter { $0.stage == .queued || $0.stage == .processing }.count }
    public var progress: Double { items.isEmpty ? 0 : Double(doneCount + failedCount) / Double(items.count) }
}

public final class BatchStore: @unchecked Sendable {
    public static let shared = BatchStore()
    private let lock = NSLock()
    private var jobs: [BatchJob] = []
    private let storeURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("RedactionEverything", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        storeURL = dir.appendingPathComponent("jobs.json")
        load()
    }

    public func load() {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: storeURL),
              let decoded = try? JSONDecoder().decode([BatchJob].self, from: data) else {
            jobs = []
            return
        }
        jobs = decoded
    }

    public func save() {
        lock.lock(); defer { lock.unlock() }
        if let data = try? JSONEncoder().encode(jobs) {
            try? data.write(to: storeURL, options: .atomic)
        }
    }

    public func all() -> [BatchJob] {
        lock.lock(); defer { lock.unlock() }
        return jobs.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func upsert(_ job: BatchJob) {
        lock.lock(); defer { lock.unlock() }
        var j = job
        j.updatedAt = Date().timeIntervalSince1970
        if let idx = jobs.firstIndex(where: { $0.id == job.id }) {
            jobs[idx] = j
        } else {
            jobs.insert(j, at: 0)
        }
        if let data = try? JSONEncoder().encode(jobs) {
            try? data.write(to: storeURL, options: .atomic)
        }
    }

    public func delete(_ id: UUID) {
        lock.lock(); defer { lock.unlock() }
        jobs.removeAll { $0.id == id }
        if let data = try? JSONEncoder().encode(jobs) {
            try? data.write(to: storeURL, options: .atomic)
        }
    }

    public func job(_ id: UUID) -> BatchJob? {
        lock.lock(); defer { lock.unlock() }
        return jobs.first { $0.id == id }
    }
}
