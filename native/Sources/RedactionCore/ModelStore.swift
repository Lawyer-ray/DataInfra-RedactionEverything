import Foundation

/// Model catalog + on-disk layout for the distributed App (Scheme B):
/// the .app ships without the large HaS NER GGUF and PP-DocLayoutV3 ONNX weights;
/// they are downloaded on first run into `~/Library/Application Support/RedactionEverything/models/`
/// (or wherever the user points via Settings → Model tab) and verified by SHA-256.
public struct ModelSpec: Sendable, Equatable {
    public let id: String            // "has_ner" | "doc_layout"
    public let displayName: String
    public let fileName: String      // name on disk (when downloaded)
    public let sizeBytes: Int64
    public let sha256: String
    /// Mirror first (hf-mirror.com), then huggingface.co — both resolve the same LFS blob.
    public let urls: [String]
    public let required: Bool        // has_ner is core; doc_layout is optional (seal layout)
    /// Alternate local file names accepted as "present" (e.g. dev Q8_0 or raw has_4.0_0.6B.gguf).
    public var aliases: [String] = []
}

public enum ModelCatalog {
    /// `xuanwulab/HaS_4.0_0.6B_GGUF` official Q4 GGUF (MIT). Smaller than the local Q8_0
    /// (397 MB vs 639 MB) and good quality for the 11 entity types; SHA-256 pinned.
    public static let hasNER = ModelSpec(
        id: "has_ner",
        displayName: "HaS 4.0 0.6B NER (Q4)",
        fileName: "has_4.0_0.6B_q4.gguf",
        sizeBytes: 396_704_320,
        sha256: "b894306ebb5449840f0b5feb0dc295c2df260492104c9433a45d2f2dde813d60",
        urls: [
            "https://hf-mirror.com/xuanwulab/HaS_4.0_0.6B_GGUF/resolve/main/has_4.0_0.6B_q4.gguf",
            "https://huggingface.co/xuanwulab/HaS_4.0_0.6B_GGUF/resolve/main/has_4.0_0.6B_q4.gguf",
        ],
        required: true,
        aliases: ["has_4.0_0.6B.Q8_0.gguf", "has_4.0_0.6B.gguf"]
    )

    /// `Bei0001/PP-DocLayoutV3-ONNX` (Apache-2.0): two files that must sit side by side.
    public static let docLayout = ModelSpec(
        id: "doc_layout",
        displayName: "PP-DocLayoutV3 seal layout (ONNX)",
        fileName: "PP-DocLayoutV3.onnx",
        sizeBytes: 5_088_167,
        sha256: "c0721928ff08741bb208ebed539c77170db5234a68cb7e546e6cc9bc172a695b",
        urls: [
            "https://hf-mirror.com/Bei0001/PP-DocLayoutV3-ONNX/resolve/main/PP-DocLayoutV3.onnx",
            "https://huggingface.co/Bei0001/PP-DocLayoutV3-ONNX/resolve/main/PP-DocLayoutV3.onnx",
        ],
        required: false
    )

    /// External weights for PP-DocLayoutV3 (must be next to the .onnx).
    public static let docLayoutData = ModelSpec(
        id: "doc_layout_data",
        displayName: "PP-DocLayoutV3 weights (.onnx.data)",
        fileName: "PP-DocLayoutV3.onnx.data",
        sizeBytes: 136_774_480,
        sha256: "34df3e4b79d7bbbf82abce1b4f3cde3d540fa57ad42ec8905c352b97c408d437",
        urls: [
            "https://hf-mirror.com/Bei0001/PP-DocLayoutV3-ONNX/resolve/main/PP-DocLayoutV3.onnx.data",
            "https://huggingface.co/Bei0001/PP-DocLayoutV3-ONNX/resolve/main/PP-DocLayoutV3.onnx.data",
        ],
        required: false
    )

    public static let all: [ModelSpec] = [hasNER, docLayout, docLayoutData]

    /// Files that make up the DocLayout model (both needed for it to load).
    public static var docLayoutFiles: [ModelSpec] { [docLayout, docLayoutData] }
}

/// Where downloaded models live + simple completion checks.
public final class ModelStore: @unchecked Sendable {
    public static let shared = ModelStore()

    private let lock = NSLock()
    private var customDir: URL?

    public init() {}

    /// Default directory: `~/Library/Application Support/RedactionEverything/models`.
    public var defaultDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("RedactionEverything/models", isDirectory: true)
    }

    /// User-overridable directory (persisted in UserDefaults `redaction_models_dir`).
    public var dir: URL {
        lock.lock(); defer { lock.unlock() }
        if let d = customDir { return d }
        if let saved = UserDefaults.standard.string(forKey: "redaction_models_dir"), !saved.isEmpty {
            let d = URL(fileURLWithPath: (saved as NSString).expandingTildeInPath, isDirectory: true)
            customDir = d
            return d
        }
        return defaultDir
    }

    public func setCustomDir(_ url: URL?) {
        lock.lock(); defer { lock.unlock() }
        if let url {
            customDir = url
            UserDefaults.standard.set(url.path, forKey: "redaction_models_dir")
        } else {
            customDir = nil
            UserDefaults.standard.removeObject(forKey: "redaction_models_dir")
        }
    }

    public func ensureDir() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    public func path(for spec: ModelSpec) -> URL {
        dir.appendingPathComponent(spec.fileName)
    }

    /// First existing file for this spec in the models dir: catalog fileName, then aliases.
    public func existingPath(for spec: ModelSpec) -> URL? {
        let fm = FileManager.default
        let main = path(for: spec)
        if fm.fileExists(atPath: main.path) { return main }
        for alias in spec.aliases {
            let p = dir.appendingPathComponent(alias)
            if fm.fileExists(atPath: p.path) { return p }
        }
        return nil
    }

    /// True when a usable file exists: exact catalog fileName with matching size,
    /// or an alias file with a plausible size (> 100 MB for the GGUF).
    public func isPresent(_ spec: ModelSpec) -> Bool {
        let fm = FileManager.default
        if let attrs = try? fm.attributesOfItem(atPath: path(for: spec).path),
           let size = attrs[.size] as? Int64, size == spec.sizeBytes { return true }
        for alias in spec.aliases {
            let p = dir.appendingPathComponent(alias)
            if let attrs = try? fm.attributesOfItem(atPath: p.path),
               let size = attrs[.size] as? Int64, size > 100_000_000 { return true }
        }
        return false
    }

    /// Streaming SHA-256 (CryptoKit) to confirm a downloaded file.
    public func verify(_ spec: ModelSpec) -> Bool {
        let p = path(for: spec)
        guard let fh = try? FileHandle(forReadingFrom: p) else { return false }
        defer { try? fh.close() }
        var hasher = _SHA256()
        while true {
            let chunk = (try? fh.read(upToCount: 4 << 20)) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return hex == spec.sha256
    }
}

/// Tiny streaming SHA-256 (no CryptoKit import needed in RedactionCore on older toolchains).
/// Uses CommonCrypto's CC_SHA256_Init/Update/Final.
import CommonCrypto
struct _SHA256 {
    private var ctx = CC_SHA256_CTX()
    init() { CC_SHA256_Init(&ctx) }
    mutating func update(data: Data) {
        data.withUnsafeBytes { buf in
            _ = CC_SHA256_Update(&ctx, buf.baseAddress, CC_LONG(buf.count))
        }
    }
    mutating func finalize() -> [UInt8] {
        var out = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        _ = CC_SHA256_Final(&out, &ctx)
        return out
    }
}
