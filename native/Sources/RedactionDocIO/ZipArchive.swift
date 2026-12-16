import Foundation
import Compression

/// Minimal ZIP reader/writer for DOCX/XLSX (pure Swift + system Compression).
/// Supports STORE (0) and DEFLATE (8) entries. No third-party runtime.
public struct ZipEntry {
    public let name: String
    public let data: Data
    public let compressionMethod: UInt16
}

public enum ZipError: Error { case invalidArchive, unsupportedCompression, corruptEntry }

public struct ZipArchive {
    public private(set) var entries: [ZipEntry]

    public init(entries: [ZipEntry]) {
        self.entries = entries
    }

    public func entry(named name: String) -> ZipEntry? {
        entries.first { $0.name == name }
    }

    public static func read(_ data: Data) throws -> ZipArchive {
        // Find End of Central Directory record (signature 0x06054b50) scanning from end.
        let bytes = [UInt8](data)
        let n = bytes.count
        guard n >= 22 else { throw ZipError.invalidArchive }
        var eocd = -1
        var i = n - 22
        while i >= 0 {
            if bytes[i] == 0x50 && bytes[i+1] == 0x4b && bytes[i+2] == 0x05 && bytes[i+3] == 0x06 {
                eocd = i
                break
            }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.invalidArchive }
        func u16(_ off: Int) -> UInt16 { UInt16(bytes[off]) | (UInt16(bytes[off+1]) << 8) }
        func u32(_ off: Int) -> UInt32 {
            UInt32(bytes[off]) | (UInt32(bytes[off+1]) << 8) | (UInt32(bytes[off+2]) << 16) | (UInt32(bytes[off+3]) << 24)
        }
        let count = Int(u16(eocd + 10))
        let cdOffset = Int(u32(eocd + 16))
        var entries: [ZipEntry] = []
        entries.reserveCapacity(count)
        var p = cdOffset
        for _ in 0..<count {
            guard p + 46 <= n, bytes[p] == 0x50, bytes[p+1] == 0x4b, bytes[p+2] == 0x01, bytes[p+3] == 0x02 else {
                throw ZipError.invalidArchive
            }
            let method = u16(p + 10)
            let compSize = Int(u32(p + 20))
            let uncompSize = Int(u32(p + 24))
            let nameLen = Int(u16(p + 28))
            let extraLen = Int(u16(p + 30))
            let commentLen = Int(u16(p + 32))
            let localHeaderOffset = Int(u32(p + 42))
            let nameData = data.subdata(in: (p + 46)..<(p + 46 + nameLen))
            let name = String(data: nameData, encoding: .utf8) ?? ""
            var compressed = Data()
            var actualMethod = method
            if localHeaderOffset + 30 <= n {
                let lp = localHeaderOffset
                if bytes[lp] == 0x50 && bytes[lp+1] == 0x4b && bytes[lp+2] == 0x03 && bytes[lp+3] == 0x04 {
                    let lNameLen = Int(u16(lp + 26))
                    let lExtraLen = Int(u16(lp + 28))
                    let dataStart = lp + 30 + lNameLen + lExtraLen
                    if dataStart + compSize <= n {
                        compressed = data.subdata(in: dataStart..<(dataStart + compSize))
                    }
                }
            }
            let payload: Data
            if method == 0 {
                payload = compressed
            } else if method == 8 {
                payload = try inflateRaw(compressed, expectedSize: uncompSize)
            } else {
                // Unknown method: keep placeholder
                actualMethod = method
                payload = compressed
            }
            entries.append(ZipEntry(name: name, data: payload, compressionMethod: actualMethod))
            p += 46 + nameLen + extraLen + commentLen
        }
        return ZipArchive(entries: entries)
    }

    public func write() throws -> Data {
        var out = Data()
        var central = Data()
        func appendU16(_ d: inout Data, _ v: UInt16) { d.append(UInt8(v & 0xff)); d.append(UInt8((v >> 8) & 0xff)) }
        func appendU32(_ d: inout Data, _ v: UInt32) {
            d.append(UInt8(v & 0xff)); d.append(UInt8((v >> 8) & 0xff))
            d.append(UInt8((v >> 16) & 0xff)); d.append(UInt8((v >> 24) & 0xff))
        }
        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let crc = Self.crc32(entry.data)
            let compressed: Data
            let method: UInt16
            if entry.name.hasSuffix("/") {
                compressed = Data(); method = 0
            } else if entry.compressionMethod == 8 {
                let def = Self.deflateRaw(entry.data)
                if def.count < entry.data.count {
                    compressed = def; method = 8
                } else {
                    compressed = entry.data; method = 0
                }
            } else if entry.name.hasSuffix(".xml") || entry.name.hasSuffix(".rels") {
                let def = Self.deflateRaw(entry.data)
                if def.count < entry.data.count && !def.isEmpty {
                    compressed = def; method = 8
                } else {
                    compressed = entry.data; method = 0
                }
            } else {
                compressed = entry.data; method = 0
            }
            let localOffset = UInt32(out.count)
            appendU32(&out, 0x04034b50)
            appendU16(&out, 20)
            appendU16(&out, 0)
            appendU16(&out, method)
            appendU16(&out, 0) // mod time
            appendU16(&out, 0) // mod date
            appendU32(&out, crc)
            appendU32(&out, UInt32(compressed.count))
            appendU32(&out, UInt32(entry.data.count))
            appendU16(&out, UInt16(nameData.count))
            appendU16(&out, 0)
            out.append(nameData)
            out.append(compressed)

            appendU32(&central, 0x02014b50)
            appendU16(&central, 20)
            appendU16(&central, 20)
            appendU16(&central, 0)
            appendU16(&central, method)
            appendU16(&central, 0)
            appendU16(&central, 0)
            appendU32(&central, crc)
            appendU32(&central, UInt32(compressed.count))
            appendU32(&central, UInt32(entry.data.count))
            appendU16(&central, UInt16(nameData.count))
            appendU16(&central, 0)
            appendU16(&central, 0)
            appendU16(&central, 0)
            appendU16(&central, 0)
            appendU32(&central, 0)
            appendU32(&central, localOffset)
            central.append(nameData)
        }
        let cdOffset = UInt32(out.count)
        out.append(central)
        appendU32(&out, 0x06054b50)
        appendU16(&out, 0)
        appendU16(&out, 0)
        appendU16(&out, UInt16(entries.count))
        appendU16(&out, UInt16(entries.count))
        appendU32(&out, UInt32(central.count))
        appendU32(&out, cdOffset)
        appendU16(&out, 0)
        return out
    }

    // MARK: - Compression (raw deflate via Compression framework)

    static func inflateRaw(_ input: Data, expectedSize: Int) throws -> Data {
        if expectedSize <= 0 { return Data() }
        var out = Data(count: expectedSize)
        let produced = input.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
            out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
                guard let srcPtr = src.bindMemory(to: UInt8.self).baseAddress,
                      let dstPtr = dst.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dstPtr, expectedSize, srcPtr, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        if produced <= 0 { throw ZipError.corruptEntry }
        return out.prefix(produced)
    }

    static func deflateRaw(_ input: Data) -> Data {
        if input.isEmpty { return Data() }
        let capacity = max(input.count + 1024, 4096)
        var out = Data(count: capacity)
        let produced = input.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
            out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
                guard let srcPtr = src.bindMemory(to: UInt8.self).baseAddress,
                      let dstPtr = dst.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_encode_buffer(dstPtr, capacity, srcPtr, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard produced > 0 else { return Data() }
        return out.prefix(produced)
    }

    static func crc32(_ data: Data) -> UInt32 {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1) }
            table[i] = c
        }
        var crc: UInt32 = 0xFFFFFFFF
        data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            for b in buf { crc = table[Int((crc ^ UInt32(b)) & 0xff)] ^ (crc >> 8) }
        }
        return crc ^ 0xFFFFFFFF
    }
}
