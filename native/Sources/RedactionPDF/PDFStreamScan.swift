import Foundation
import Compression

/// Decompress all FlateDecode streams in a PDF's raw bytes for residual-leak scanning
/// (mirrors oracle_dump.py's xref stream scan without needing PDFium xref APIs).
public enum PDFStreamScan {
    public static func inflateStreams(_ data: Data) -> String {
        let bytes = [UInt8](data)
        var out = ""
        var i = 0
        let n = bytes.count
        while i < n {
            // find "stream" keyword followed by EOL
            guard let sIdx = find(bytes, pattern: Array("stream".utf8), from: i) else { break }
            var start = sIdx + 6
            if start < n && bytes[start] == 0x0D { start += 1 }
            if start < n && bytes[start] == 0x0A { start += 1 }
            guard let eIdx = find(bytes, pattern: Array("endstream".utf8), from: start) else { break }
            let streamBytes = Data(bytes[start..<eIdx])
            out += inflate(streamBytes) + "\n"
            out += String(decoding: streamBytes, as: UTF8.self) + "\n"
            i = eIdx + 9
        }
        return out
    }

    static func find(_ hay: [UInt8], pattern: [UInt8], from: Int) -> Int? {
        guard !pattern.isEmpty, from < hay.count else { return nil }
        let limit = hay.count - pattern.count
        if limit < from { return nil }
        var i = from
        while i <= limit {
            if hay[i] == pattern[0] {
                var match = true
                for j in 1..<pattern.count where hay[i + j] != pattern[j] { match = false; break }
                if match { return i }
            }
            i += 1
        }
        return nil
    }

    static func inflate(_ compressed: Data) -> String {
        if compressed.isEmpty { return "" }
        // zlib inflate (streams encoded with FlateDecode have a zlib header).
        let capacity = max(compressed.count * 4, 4096)
        var out = Data(count: capacity)
        let produced = compressed.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
            out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
                guard let srcPtr = src.bindMemory(to: UInt8.self).baseAddress,
                      let dstPtr = dst.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dstPtr, capacity, srcPtr, compressed.count, nil, COMPRESSION_ZLIB)
            }
        }
        if produced <= 0 { return "" }
        return String(decoding: out.prefix(produced), as: UTF8.self)
    }
}
