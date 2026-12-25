import Foundation
import CommonCrypto
import CryptoKit

/// Pure-Swift cryptographic and `player_*` payload helpers for online source resolvers.
public enum SourceCrypto {
    public struct PlayerPayload: Sendable, Equatable {
        public let url: String
        public let rawURL: String
        public let from: String?
        public let id: String?
        public let encrypt: Int
    }

    public static func aesCBCDecrypt(base64: String, key: String, iv: String) throws -> String {
        guard let cipherData = Data(base64Encoded: base64.trimmingCharacters(in: .whitespacesAndNewlines)),
              !cipherData.isEmpty else {
            throw DirectServiceError("片源密文 Base64 无效。")
        }
        let keyData = Data(key.utf8)
        let ivData = Data(iv.utf8)
        return try aesDecrypt(cipherData: cipherData, keyData: keyData, ivData: ivData, options: CCOptions(kCCOptionPKCS7Padding))
    }

    public static func aesCBCDecryptIVPrefix(base64: String, key: String) throws -> String {
        guard let raw = Data(base64Encoded: base64.trimmingCharacters(in: .whitespacesAndNewlines)),
              raw.count > kCCBlockSizeAES128 else {
            throw DirectServiceError("片源密文长度不足。")
        }
        let ivData = raw.prefix(kCCBlockSizeAES128)
        let cipherData = raw.dropFirst(kCCBlockSizeAES128)
        let keyData = Data(key.utf8)
        return try aesDecrypt(cipherData: Data(cipherData), keyData: keyData, ivData: Data(ivData), options: CCOptions(kCCOptionPKCS7Padding))
    }

    public static func aesECBDecrypt(base64: String, key: String) throws -> String {
        guard let cipherData = Data(base64Encoded: base64.trimmingCharacters(in: .whitespacesAndNewlines)),
              !cipherData.isEmpty else {
            throw DirectServiceError("片源密文 Base64 无效。")
        }
        let keyData = Data(key.utf8)
        return try aesDecrypt(cipherData: cipherData, keyData: keyData, ivData: nil, options: CCOptions(kCCOptionPKCS7Padding | kCCOptionECBMode))
    }

    public static func md5Hex(_ input: String) -> String {
        Insecure.MD5.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256Hex(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public static func decodePlayerAaaa(_ html: String) -> PlayerPayload? {
        guard let regex = try? NSRegularExpression(
            pattern: #"(?:var|let|const)?\s*player_[A-Za-z0-9_]+\s*=\s*(\{.*?\})\s*(?:;|</script>)"#,
            options: [.dotMatchesLineSeparators]
        ),
        let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
        let range = Range(match.range(at: 1), in: html) else {
            return nil
        }
        let jsonText = String(html[range])
        guard let json = try? JSONSerialization.jsonObject(with: Data(jsonText.utf8)) as? [String: Any],
              let jsonURL = json["url"] as? String else {
            return nil
        }
        let originalRawURL = jsonURL.replacingOccurrences(of: "\\/", with: "/")
        var rawURL = jsonURL
        let encrypt: Int
        if let num = json["encrypt"] as? Int {
            encrypt = num
        } else if let str = json["encrypt"] as? String, let parsed = Int(str) {
            encrypt = parsed
        } else {
            encrypt = 0
        }
        if encrypt == 2 {
            if let decoded = Data(base64Encoded: rawURL).flatMap({ String(data: $0, encoding: .utf8) }) {
                rawURL = decoded.removingPercentEncoding ?? decoded
            } else {
                rawURL = originalRawURL
            }
        } else if encrypt == 1 {
            rawURL = rawURL.removingPercentEncoding ?? rawURL
        }
        rawURL = rawURL.replacingOccurrences(of: "\\/", with: "/")
        let from = (json["from"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let idValue: String?
        if let str = json["id"] as? String {
            idValue = str
        } else if let num = json["id"] as? NSNumber {
            idValue = num.stringValue
        } else {
            idValue = nil
        }
        return PlayerPayload(url: rawURL, rawURL: originalRawURL, from: from, id: idValue, encrypt: encrypt)
    }

    private static func aesDecrypt(cipherData: Data, keyData: Data, ivData: Data?, options: CCOptions) throws -> String {
        guard [kCCKeySizeAES128, kCCKeySizeAES192, kCCKeySizeAES256].contains(keyData.count) else {
            throw DirectServiceError("片源 AES 密钥长度不受支持。")
        }
        if let ivData, ivData.count != kCCBlockSizeAES128 {
            throw DirectServiceError("片源 AES IV 长度不受支持。")
        }
        var outBytes = [UInt8](repeating: 0, count: cipherData.count + kCCBlockSizeAES128)
        var outLength: size_t = 0
        let status: CCCryptorStatus = cipherData.withUnsafeBytes { cipherBuf in
            keyData.withUnsafeBytes { keyBuf in
                if let ivData {
                    return ivData.withUnsafeBytes { ivBuf in
                        CCCrypt(
                            CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            options,
                            keyBuf.baseAddress,
                            keyData.count,
                            ivBuf.baseAddress,
                            cipherBuf.baseAddress,
                            cipherData.count,
                            &outBytes,
                            outBytes.count,
                            &outLength
                        )
                    }
                } else {
                    return CCCrypt(
                        CCOperation(kCCDecrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        options,
                        keyBuf.baseAddress,
                        keyData.count,
                        nil,
                        cipherBuf.baseAddress,
                        cipherData.count,
                        &outBytes,
                        outBytes.count,
                        &outLength
                    )
                }
            }
        }
        guard status == kCCSuccess else {
            throw DirectServiceError("片源 AES 解密失败。")
        }
        let plain = Data(outBytes.prefix(outLength))
        guard let text = String(data: plain, encoding: .utf8) else {
            throw DirectServiceError("片源解密结果不是有效文本。")
        }
        return text
    }
}
