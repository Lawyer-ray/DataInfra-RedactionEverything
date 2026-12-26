import Foundation

/// Background-friendly downloader for the model catalog (Scheme B).
/// Downloads into `ModelStore.dir/<file>.part`, resumes with HTTP Range when possible,
/// tries mirror then origin, verifies SHA-256 and atomically moves into place.
public final class ModelDownloader: NSObject, @unchecked Sendable {
    public struct Progress: Sendable {
        public var specID: String
        public var receivedBytes: Int64
        public var totalBytes: Int64
        public var fraction: Double { totalBytes > 0 ? min(1, Double(receivedBytes) / Double(totalBytes)) : 0 }
    }

    public enum DownloadError: LocalizedError {
        case http(Int)
        case transport(String)
        case checksumMismatch(expected: String, actual: String)
        case cancelled
        case moveFailed(String)

        public var errorDescription: String? {
            switch self {
            case .http(let code): return "HTTP \(code)"
            case .transport(let m): return m
            case .checksumMismatch(let e, let a): return "SHA-256 mismatch (expected \(e.prefix(12))…, got \(a.prefix(12))…)"
            case .cancelled: return "Cancelled"
            case .moveFailed(let m): return m
            }
        }
    }

    /// Progress callback (called on an arbitrary queue; hop to main in the UI).
    public var onProgress: ((Progress) -> Void)?

    private var currentTask: URLSessionDataTask?
    private var session: URLSession!
    private var spec: ModelSpec?
    private var destination: URL?
    private var partFile: URL?
    private var fileHandle: FileHandle?
    private var expectedBytes: Int64 = 0
    private var received: Int64 = 0
    private var urlIndex = 0
    private var urls: [URL] = []
    private var completion: ((Result<URL, Error>) -> Void)?
    private let lock = NSLock()

    public override init() {
        super.init()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 3600
        cfg.httpAdditionalHeaders = ["User-Agent": "RedactionEverything-macOS/1.0"]
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }

    public var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return currentTask != nil
    }

    /// Start (or resume) downloading `spec` into `store`. `preferMirror` picks hf-mirror first.
    public func start(spec: ModelSpec, store: ModelStore, preferMirror: Bool = true,
                      completion: @escaping (Result<URL, Error>) -> Void) {
        lock.lock()
        if currentTask != nil { lock.unlock(); completion(.failure(DownloadError.transport("another download is in progress"))); return }
        store.ensureDir()
        let dest = store.path(for: spec)
        let part = dest.appendingPathExtension("part")
        self.spec = spec
        self.destination = dest
        self.partFile = part
        self.completion = completion
        self.expectedBytes = spec.sizeBytes
        self.urls = preferMirror ? spec.urls.compactMap(URL.init(string:)) : spec.urls.reversed().compactMap(URL.init(string:))
        self.urlIndex = 0
        self.received = FileManager.default.fileExists(atPath: part.path)
            ? (try? FileManager.default.attributesOfItem(atPath: part.path)[.size] as? Int64) ?? 0 : 0
        if !FileManager.default.fileExists(atPath: part.path) {
            FileManager.default.createFile(atPath: part.path, contents: nil)
            self.received = 0
        }
        self.fileHandle = try? FileHandle(forWritingTo: part)
        self.fileHandle?.seekToEndOfFile()
        lock.unlock()
        startNextURL()
    }

    private func startNextURL() {
        lock.lock()
        guard urlIndex < urls.count else {
            lock.unlock()
            finish(.failure(DownloadError.transport("all mirrors failed")))
            return
        }
        let url = urls[urlIndex]
        var req = URLRequest(url: url)
        if received > 0 { req.setValue("bytes=\(received)-", forHTTPHeaderField: "Range") }
        let task = session.dataTask(with: req)
        currentTask = task
        lock.unlock()
        task.resume()
    }

    public func cancel() {
        lock.lock()
        currentTask?.cancel()
        lock.unlock()
        finish(.failure(DownloadError.cancelled))
    }

    private func finish(_ result: Result<URL, Error>) {
        lock.lock()
        if completion == nil { lock.unlock(); return }
        let cb = completion
        completion = nil
        currentTask = nil
        try? fileHandle?.close()
        fileHandle = nil
        let part = partFile
        let dest = destination
        let spec = self.spec
        lock.unlock()

        switch result {
        case .success:
            guard let part, let dest, let spec else { cb?(.failure(DownloadError.moveFailed("no state"))); return }
            // Verify checksum on the complete part file
            let verifyStore = ModelStore()
            let tmpSpec = ModelSpec(id: spec.id, displayName: spec.displayName, fileName: dest.lastPathComponent,
                                    sizeBytes: spec.sizeBytes, sha256: spec.sha256, urls: spec.urls, required: spec.required)
            _ = tmpSpec
            let hex = Self.sha256Hex(of: part)
            if hex != spec.sha256 {
                try? FileManager.default.removeItem(at: part)
                cb?(.failure(DownloadError.checksumMismatch(expected: spec.sha256, actual: hex)))
                return
            }
            do {
                if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
                try FileManager.default.moveItem(at: part, to: dest)
                cb?(.success(dest))
            } catch {
                cb?(.failure(DownloadError.moveFailed(error.localizedDescription)))
            }
        case .failure(let err):
            cb?(.failure(err))
        }
    }

    static func sha256Hex(of url: URL) -> String {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? fh.close() }
        var h = _SHA256()
        while true {
            let chunk = (try? fh.read(upToCount: 4 << 20)) ?? Data()
            if chunk.isEmpty { break }
            h.update(data: chunk)
        }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

extension ModelDownloader: URLSessionDataDelegate {
    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                           completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        lock.lock()
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 416 && received >= expectedBytes {
            // already have full file
            lock.unlock()
            completionHandler(.cancel)
            finish(.success(destination!))
            return
        }
        if status == 206 {
            // server honored range
        } else if status == 200 {
            // server ignored Range: restart from zero
            received = 0
            try? fileHandle?.truncate(atOffset: 0)
            try? fileHandle?.seek(toOffset: 0)
        } else if status >= 400 {
            urlIndex += 1
            lock.unlock()
            completionHandler(.cancel)
            startNextURL()
            return
        }
        lock.unlock()
        completionHandler(.allow)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        try? fileHandle?.write(contentsOf: data)
        received += Int64(data.count)
        let specID = spec?.id ?? ""
        let total = expectedBytes
        let recv = received
        lock.unlock()
        onProgress?(Progress(specID: specID, receivedBytes: recv, totalBytes: total))
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let specID = spec?.id ?? ""
        let recv = received
        let total = expectedBytes
        let isCancelled = (error as NSError?)?.code == NSURLErrorCancelled
        lock.unlock()
        if let error, !isCancelled {
            // try next mirror on transport errors
            urlIndex += 1
            if urlIndex < urls.count {
                startNextURL()
                return
            }
            finish(.failure(DownloadError.transport(error.localizedDescription)))
            return
        }
        if isCancelled {
            // If the task was cancelled because of a 4xx we already moved on; otherwise treat as cancel
            if completion != nil {
                finish(.failure(DownloadError.cancelled))
            }
            return
        }
        if recv >= total {
            finish(.success(destination!))
        } else {
            // server closed early — resume from current offset trying next mirror/attempt
            if urlIndex + 1 < urls.count { urlIndex += 1 }
            startNextURL()
        }
        _ = specID
    }
}
