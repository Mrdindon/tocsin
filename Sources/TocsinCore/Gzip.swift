import Foundation
import zlib

public struct GzipError: Error, LocalizedError {
    public let code: Int32
    public var errorDescription: String? { "gzip: zlib error \(code)" }
}

/// Standard gzip compression (readable with `gunzip` / `zcat`).
public enum Gzip {
    private static let chunk = 64 * 1024

    public static func compress(_ data: Data) throws -> Data {
        var strm = z_stream()
        var rc = deflateInit2_(&strm, Z_BEST_COMPRESSION, Z_DEFLATED, 15 + 16, 8, Z_DEFAULT_STRATEGY,
                               ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard rc == Z_OK else { throw GzipError(code: rc) }
        defer { deflateEnd(&strm) }

        var out = Data()
        var buffer = [UInt8](repeating: 0, count: chunk)
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            strm.next_in = UnsafeMutablePointer<Bytef>(mutating: raw.bindMemory(to: Bytef.self).baseAddress)
            strm.avail_in = uInt(raw.count)
            repeat {
                rc = buffer.withUnsafeMutableBufferPointer { buf -> Int32 in
                    strm.next_out = buf.baseAddress
                    strm.avail_out = uInt(chunk)
                    return deflate(&strm, Z_FINISH)
                }
                guard rc == Z_OK || rc == Z_STREAM_END else { throw GzipError(code: rc) }
                out.append(buffer, count: chunk - Int(strm.avail_out))
            } while rc != Z_STREAM_END
        }
        return out
    }

    public static func decompress(_ data: Data) throws -> Data {
        var strm = z_stream()
        var rc = inflateInit2_(&strm, 15 + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard rc == Z_OK else { throw GzipError(code: rc) }
        defer { inflateEnd(&strm) }

        var out = Data()
        var buffer = [UInt8](repeating: 0, count: chunk)
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            strm.next_in = UnsafeMutablePointer<Bytef>(mutating: raw.bindMemory(to: Bytef.self).baseAddress)
            strm.avail_in = uInt(raw.count)
            repeat {
                rc = buffer.withUnsafeMutableBufferPointer { buf -> Int32 in
                    strm.next_out = buf.baseAddress
                    strm.avail_out = uInt(chunk)
                    return inflate(&strm, Z_NO_FLUSH)
                }
                guard rc == Z_OK || rc == Z_STREAM_END else { throw GzipError(code: rc) }
                let produced = chunk - Int(strm.avail_out)
                out.append(buffer, count: produced)
                // Truncated stream: no input left, nothing produced, and no end of stream.
                if rc == Z_OK && strm.avail_in == 0 && produced == 0 { throw GzipError(code: Z_DATA_ERROR) }
            } while rc != Z_STREAM_END
        }
        return out
    }
}
