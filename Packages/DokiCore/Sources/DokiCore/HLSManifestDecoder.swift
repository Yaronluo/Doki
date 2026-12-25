import Foundation

/// The public `enc` playlist wire format used by Animoe. This is playlist
/// obfuscation, not video decoding or a browser runtime. Protocol reference:
/// AniBakaBaka/AniBaka b66dcda, lib/source/hls/hls_manifest_decoder.dart.
/// Independently implemented here; no upstream runtime or source is linked.
public enum HLSManifestDecoder {
    public static func text(_ input: Data) throws -> String {
        guard input.count <= 1024 * 1024 else { throw DirectServiceError("播放列表超过上限。") }
        let encoded = input.starts(with: [0x65, 0x6e, 0x63])
        let bytes: Data
        if encoded {
            guard input.count > 3 else { throw DirectServiceError("编码播放列表不完整。") }
            // Index the mask by the original wire offset, including the marker.
            // Restarting at zero corrupts the first three phases of every block.
            let mask: [UInt8] = [0x35, 0x7a, 0x73, 0x02, 0xb3, 0xe9, 0x90, 0x90, 0x90, 0x90]
            bytes = Data(input.enumerated().dropFirst(3).map { offset, byte in byte ^ mask[offset % mask.count] })
        } else { bytes = input }
        guard var value = String(data: bytes, encoding: .utf8) else { throw DirectServiceError("播放列表编码损坏或暂未支持。") }
        if encoded {
            guard let header = value.range(of: "#EXTM3U") else { throw DirectServiceError("编码播放列表没有有效HLS头。") }
            value = String(value[header.lowerBound...])
        }
        return value
    }
}
