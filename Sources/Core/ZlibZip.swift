import Foundation
import zlib

/// RFC 1950 zlib compression (matches Java Deflater/Inflater for SCHEDR1: friend codes)
/// plus lightweight ZIP archive creator/extractor for BackupManager.
enum ZlibHelper {
    static func compress(_ input: Data) -> Data? {
        guard !input.isEmpty else { return Data() }
        var stream = z_stream()
        var status = deflateInit_(&stream, Z_BEST_COMPRESSION, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { return nil }
        defer { deflateEnd(&stream) }

        var output = Data()
        let chunkSize = 16384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        input.withUnsafeBytes { srcPtr in
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: srcPtr.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(input.count)
            repeat {
                buffer.withUnsafeMutableBytes { dstPtr in
                    stream.next_out = dstPtr.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(chunkSize)
                    status = deflate(&stream, Z_FINISH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    output.append(buffer, count: produced)
                }
            } while status == Z_OK
        }
        return status == Z_STREAM_END ? output : nil
    }

    static func decompress(_ input: Data, maxBytes: Int = 16 * 1024 * 1024) -> Data? {
        guard !input.isEmpty else { return Data() }
        var stream = z_stream()
        var status = inflateInit_(&stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { return nil }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 16384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        input.withUnsafeBytes { srcPtr in
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: srcPtr.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(input.count)
            repeat {
                buffer.withUnsafeMutableBytes { dstPtr in
                    stream.next_out = dstPtr.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(chunkSize)
                    status = inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    output.append(buffer, count: produced)
                    if output.count > maxBytes {
                        status = Z_DATA_ERROR
                        break
                    }
                }
            } while status == Z_OK
        }
        return status == Z_STREAM_END ? output : nil
    }

    static func rawDeflate(_ input: Data) -> Data? {
        if input.isEmpty { return Data() }
        var stream = z_stream()
        var status = deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { return nil }
        defer { deflateEnd(&stream) }

        var output = Data()
        let chunkSize = 16384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        input.withUnsafeBytes { srcPtr in
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: srcPtr.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(input.count)
            repeat {
                buffer.withUnsafeMutableBytes { dstPtr in
                    stream.next_out = dstPtr.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(chunkSize)
                    status = deflate(&stream, Z_FINISH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 { output.append(buffer, count: produced) }
            } while status == Z_OK
        }
        return status == Z_STREAM_END ? output : nil
    }

    static func rawInflate(_ input: Data, maxBytes: Int = 60 * 1024 * 1024) -> Data? {
        if input.isEmpty { return Data() }
        var stream = z_stream()
        var status = inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { return nil }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 16384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        input.withUnsafeBytes { srcPtr in
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: srcPtr.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(input.count)
            repeat {
                buffer.withUnsafeMutableBytes { dstPtr in
                    stream.next_out = dstPtr.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(chunkSize)
                    status = inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    output.append(buffer, count: produced)
                    if output.count > maxBytes {
                        status = Z_DATA_ERROR
                        break
                    }
                }
            } while status == Z_OK
        }
        return status == Z_STREAM_END ? output : nil
    }

    static func crc32(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { ptr in
            let base = ptr.bindMemory(to: Bytef.self).baseAddress
            return UInt32(zlib.crc32(0, base, uInt(data.count)))
        }
    }
}

/// Minimal standards-compliant ZIP writer/reader (Stored + Deflate) for BackupManager.
enum MiniZip {
    struct Entry {
        let name: String
        let data: Data
    }

    static func createArchive(entries: [Entry]) -> Data {
        var archive = Data()
        var centralDir = Data()
        var count: UInt16 = 0

        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let crc = ZlibHelper.crc32(entry.data)
            let compressed = ZlibHelper.rawDeflate(entry.data) ?? entry.data
            let useDeflate = compressed.count < entry.data.count
            let payload = useDeflate ? compressed : entry.data
            let method: UInt16 = useDeflate ? 8 : 0
            let localOffset = UInt32(archive.count)

            // Local file header
            archive.appendLE(UInt32(0x04034b50))
            archive.appendLE(UInt16(20)) // version needed
            archive.appendLE(UInt16(0x0800)) // UTF-8 flag
            archive.appendLE(method)
            archive.appendLE(UInt16(0)) // mod time
            archive.appendLE(UInt16(0)) // mod date
            archive.appendLE(crc)
            archive.appendLE(UInt32(payload.count))
            archive.appendLE(UInt32(entry.data.count))
            archive.appendLE(UInt16(nameData.count))
            archive.appendLE(UInt16(0)) // extra len
            archive.append(nameData)
            archive.append(payload)

            // Central directory header
            centralDir.appendLE(UInt32(0x02014b50))
            centralDir.appendLE(UInt16(20)) // version made by
            centralDir.appendLE(UInt16(20)) // version needed
            centralDir.appendLE(UInt16(0x0800))
            centralDir.appendLE(method)
            centralDir.appendLE(UInt16(0))
            centralDir.appendLE(UInt16(0))
            centralDir.appendLE(crc)
            centralDir.appendLE(UInt32(payload.count))
            centralDir.appendLE(UInt32(entry.data.count))
            centralDir.appendLE(UInt16(nameData.count))
            centralDir.appendLE(UInt16(0)) // extra
            centralDir.appendLE(UInt16(0)) // comment
            centralDir.appendLE(UInt16(0)) // disk
            centralDir.appendLE(UInt16(0)) // internal attrs
            centralDir.appendLE(UInt32(0)) // external attrs
            centralDir.appendLE(localOffset)
            centralDir.append(nameData)
            count &+= 1
        }

        let cdOffset = UInt32(archive.count)
        archive.append(centralDir)

        // End of central directory
        archive.appendLE(UInt32(0x06054b50))
        archive.appendLE(UInt16(0))
        archive.appendLE(UInt16(0))
        archive.appendLE(count)
        archive.appendLE(count)
        archive.appendLE(UInt32(centralDir.count))
        archive.appendLE(cdOffset)
        archive.appendLE(UInt16(0))
        return archive
    }

    static func extractArchive(_ data: Data) -> [Entry] {
        var entries: [Entry] = []
        let bytes = [UInt8](data)
        let n = bytes.count
        // Find EOCD signature 0x06054b50 from end
        var eocdPos = -1
        let minPos = max(0, n - 65557)
        if n >= 22 {
            for i in stride(from: n - 22, through: minPos, by: -1) {
                if bytes[i] == 0x50 && bytes[i+1] == 0x4b && bytes[i+2] == 0x05 && bytes[i+3] == 0x06 {
                    eocdPos = i
                    break
                }
            }
        }
        guard eocdPos >= 0 else { return [] }
        let cdCount = Int(readU16(bytes, eocdPos + 10))
        var pos = Int(readU32(bytes, eocdPos + 16))

        for _ in 0..<cdCount {
            guard pos + 46 <= n, readU32(bytes, pos) == 0x02014b50 else { break }
            let method = readU16(bytes, pos + 10)
            let compSize = Int(readU32(bytes, pos + 20))
            let nameLen = Int(readU16(bytes, pos + 28))
            let extraLen = Int(readU16(bytes, pos + 30))
            let commentLen = Int(readU16(bytes, pos + 32))
            let localOffset = Int(readU32(bytes, pos + 42))
            guard pos + 46 + nameLen <= n else { break }
            let name = String(bytes: bytes[(pos + 46)..<(pos + 46 + nameLen)], encoding: .utf8) ?? ""
            pos += 46 + nameLen + extraLen + commentLen

            guard localOffset + 30 <= n, readU32(bytes, localOffset) == 0x04034b50 else { continue }
            let lNameLen = Int(readU16(bytes, localOffset + 26))
            let lExtraLen = Int(readU16(bytes, localOffset + 28))
            let dataStart = localOffset + 30 + lNameLen + lExtraLen
            guard dataStart + compSize <= n else { continue }
            let raw = Data(bytes[dataStart..<(dataStart + compSize)])
            if method == 0 {
                entries.append(Entry(name: name, data: raw))
            } else if method == 8, let inflated = ZlibHelper.rawInflate(raw) {
                entries.append(Entry(name: name, data: inflated))
            }
        }
        return entries
    }

    private static func readU16(_ b: [UInt8], _ o: Int) -> UInt16 {
        UInt16(b[o]) | (UInt16(b[o + 1]) << 8)
    }
    private static func readU32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | (UInt32(b[o + 1]) << 8) | (UInt32(b[o + 2]) << 16) | (UInt32(b[o + 3]) << 24)
    }
}

private extension Data {
    mutating func appendLE(_ v: UInt16) {
        var x = v.littleEndian
        Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) }
    }
    mutating func appendLE(_ v: UInt32) {
        var x = v.littleEndian
        Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) }
    }
}
