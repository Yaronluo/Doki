import Foundation

/// Detects image-disguised MPEG-TS segments and inspects MP4 container headers.
public enum MPEGTSPrefixStripper {
    private static let pngMagic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    private static let gifMagic: [UInt8] = [0x47, 0x49, 0x46, 0x38]
    private static let jpegMagic: [UInt8] = [0xFF, 0xD8, 0xFF]
    private static let bmpMagic: [UInt8] = [0x42, 0x4D]
    private static let pngIENDTrailer: [UInt8] = [0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82]

    public static func hasImageMagicPrefix(_ data: Data) -> Bool {
        let head = [UInt8](data.prefix(12))
        if head.count >= 8, head.starts(with: pngMagic) { return true }
        if head.count >= 4, head.starts(with: gifMagic) { return true }
        if head.count >= 3, head.starts(with: jpegMagic) { return true }
        if head.count >= 2, head.starts(with: bmpMagic) { return true }
        if head.count >= 12,
           head[0] == 0x52, head[1] == 0x49, head[2] == 0x46, head[3] == 0x46,
           head[8] == 0x57, head[9] == 0x45, head[10] == 0x42, head[11] == 0x50 {
            return true
        }
        return false
    }

    public static func stripOffset(in data: Data) -> Int? {
        guard !data.isEmpty else { return nil }
        let bytes = [UInt8](data.prefix(8192))
        guard bytes[0] != 0x47, hasImageMagicPrefix(data) else { return nil }

        // PNG fast path: most fake PNG headers end cleanly at IEND + CRC followed by 0x47.
        if bytes.count >= pngIENDTrailer.count + 1 {
            for idx in 0...(bytes.count - pngIENDTrailer.count - 1) {
                if bytes[idx..<(idx + pngIENDTrailer.count)].elementsEqual(pngIENDTrailer) {
                    let pos = idx + pngIENDTrailer.count
                    if pos < bytes.count,
                       bytes[pos] == 0x47,
                       (pos + 188 >= bytes.count || bytes[pos + 188] == 0x47) {
                        return pos
                    }
                }
            }
        }

        // Generic sync scan fallback for custom/truncated image headers.
        if bytes.count >= 564 {
            let upper = min(bytes.count - 376, 8192)
            for pos in 1..<upper {
                if bytes[pos] == 0x47, bytes[pos + 188] == 0x47, bytes[pos + 376] == 0x47 {
                    return pos
                }
            }
        } else if bytes.count > 189 {
            for pos in 1..<(bytes.count - 188) {
                if bytes[pos] == 0x47, bytes[pos + 188] == 0x47 {
                    return pos
                }
            }
        }
        return nil
    }

    public static func isMP4Prefix(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        let head = [UInt8](data.prefix(12))
        return head[4] == 0x66 && head[5] == 0x74 && head[6] == 0x79 && head[7] == 0x70
    }

    public static func extractMP4Dimensions(from data: Data) -> (width: Int, height: Int)? {
        let bytes = [UInt8](data)
        guard bytes.count >= 96 else { return nil }
        var best: (width: Int, height: Int)?
        let target: [UInt8] = [0x74, 0x6B, 0x68, 0x64] // "tkhd"
        for pos in 4...(bytes.count - 88) {
            guard bytes[pos] == target[0],
                  bytes[pos + 1] == target[1],
                  bytes[pos + 2] == target[2],
                  bytes[pos + 3] == target[3] else { continue }
            let version = bytes[pos + 4]
            guard version == 0 || version == 1 else { continue }
            let expectedBoxSize = version == 1 ? 104 : 92
            let boxSize = (Int(bytes[pos - 4]) << 24)
                | (Int(bytes[pos - 3]) << 16)
                | (Int(bytes[pos - 2]) << 8)
                | Int(bytes[pos - 1])
            guard boxSize == expectedBoxSize else { continue }
            let off = pos + 4 + (version == 1 ? 88 : 76)
            guard off + 8 <= bytes.count else { continue }
            let width = (Int(bytes[off]) << 8) | Int(bytes[off + 1])
            let height = (Int(bytes[off + 4]) << 8) | Int(bytes[off + 5])
            guard (160...4320).contains(width), (160...4320).contains(height) else { continue }
            if best == nil || height > best!.height {
                best = (width, height)
            }
        }
        return best
    }
}
