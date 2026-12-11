import Foundation
import CryptoKit
import CommonCrypto
import Security

enum ExpressCrypto {
    static func md5Hex(_ input: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func sha1Data(_ input: String) -> Data {
        let digest = Insecure.SHA1.hash(data: Data(input.utf8))
        return Data(digest)
    }

    static func randomASCII(length: Int, charset: String) -> String {
        let chars = Array(charset)
        return String((0..<length).map { _ in chars[Int.random(in: 0..<chars.count)] })
    }

    // MARK: - AES-128-ECB Decrypt (SF YJY-Auth k/v)

    static func aes128ECBDecrypt(base64Cipher: String, key: Data) -> Data? {
        guard let cipher = Data(base64Encoded: base64Cipher), key.count == kCCKeySizeAES128 else { return nil }
        let outLen = cipher.count + kCCBlockSizeAES128
        var outBuf = Data(count: outLen)
        var numBytes = 0
        let status = outBuf.withUnsafeMutableBytes { outPtr in
            cipher.withUnsafeBytes { inPtr in
                key.withUnsafeBytes { keyPtr in
                    CCCrypt(
                        CCOperation(kCCDecrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionECBMode | kCCOptionPKCS7Padding),
                        keyPtr.baseAddress, kCCKeySizeAES128,
                        nil,
                        inPtr.baseAddress, cipher.count,
                        outPtr.baseAddress, outLen,
                        &numBytes
                    )
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        outBuf.removeSubrange(numBytes..<outBuf.count)
        return outBuf
    }

    // MARK: - AES-128-CBC Encrypt / Decrypt (PDD 54002 2FA)

    static func aes128CBCEncrypt(plaintext: String, key: String, iv: String) -> String? {
        let inData = Data(plaintext.utf8)
        let keyData = Data(key.utf8)
        let ivData = Data(iv.utf8)
        guard keyData.count == kCCKeySizeAES128, ivData.count == kCCBlockSizeAES128 else { return nil }
        let outLen = inData.count + kCCBlockSizeAES128
        var outBuf = Data(count: outLen)
        var numBytes = 0
        let status = outBuf.withUnsafeMutableBytes { outPtr in
            inData.withUnsafeBytes { inPtr in
                keyData.withUnsafeBytes { keyPtr in
                    ivData.withUnsafeBytes { ivPtr in
                        CCCrypt(
                            CCOperation(kCCEncrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyPtr.baseAddress, kCCKeySizeAES128,
                            ivPtr.baseAddress,
                            inPtr.baseAddress, inData.count,
                            outPtr.baseAddress, outLen,
                            &numBytes
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        outBuf.removeSubrange(numBytes..<outBuf.count)
        return outBuf.base64EncodedString()
    }

    static func aes128CBCDecrypt(base64Cipher: String, key: String, iv: String) -> String? {
        guard let cipher = Data(base64Encoded: base64Cipher) else { return nil }
        let keyData = Data(key.utf8)
        let ivData = Data(iv.utf8)
        guard keyData.count == kCCKeySizeAES128, ivData.count == kCCBlockSizeAES128 else { return nil }
        let outLen = cipher.count + kCCBlockSizeAES128
        var outBuf = Data(count: outLen)
        var numBytes = 0
        let status = outBuf.withUnsafeMutableBytes { outPtr in
            cipher.withUnsafeBytes { inPtr in
                keyData.withUnsafeBytes { keyPtr in
                    ivData.withUnsafeBytes { ivPtr in
                        CCCrypt(
                            CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyPtr.baseAddress, kCCKeySizeAES128,
                            ivPtr.baseAddress,
                            inPtr.baseAddress, cipher.count,
                            outPtr.baseAddress, outLen,
                            &numBytes
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        outBuf.removeSubrange(numBytes..<outBuf.count)
        return String(data: outBuf, encoding: .utf8)
    }

    // MARK: - RSA-2048 PKCS#1 v1.5 Encrypt (PDD 54002 2FA)

    static func rsaEncryptPKCS1(plaintext: String, modulusHex: String, exponentBytes: [UInt8] = [0x01, 0x00, 0x01]) -> String? {
        guard let modData = hexToData(modulusHex) else { return nil }
        // Build PKCS#1 RSAPublicKey DER: SEQUENCE { INTEGER modulus, INTEGER exponent }
        let derMod = asn1Integer(modData)
        let derExp = asn1Integer(Data(exponentBytes))
        let derKey = asn1Sequence(derMod + derExp)

        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits as String: 2048
        ]
        var err: Unmanaged<CFError>?
        guard let secKey = SecKeyCreateWithData(derKey as CFData, attrs as CFDictionary, &err) else {
            return nil
        }
        guard let encrypted = SecKeyCreateEncryptedData(
            secKey,
            .rsaEncryptionPKCS1,
            Data(plaintext.utf8) as CFData,
            &err
        ) as Data? else {
            return nil
        }
        return encrypted.base64EncodedString()
    }

    private static func hexToData(_ hex: String) -> Data? {
        var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.count % 2 != 0 { clean = "0" + clean }
        var data = Data(capacity: clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let b = UInt8(clean[idx..<next], radix: 16) else { return nil }
            data.append(b)
            idx = next
        }
        return data
    }

    private static func asn1Length(_ len: Int) -> Data {
        if len < 0x80 { return Data([UInt8(len)]) }
        var bytes: [UInt8] = []
        var rem = len
        while rem > 0 {
            bytes.insert(UInt8(rem & 0xFF), at: 0)
            rem >>= 8
        }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }

    private static func asn1Integer(_ raw: Data) -> Data {
        var trimmed = raw
        while trimmed.count > 1 && trimmed.first == 0x00 {
            trimmed.removeFirst()
        }
        if let first = trimmed.first, (first & 0x80) != 0 {
            trimmed.insert(0x00, at: 0)
        }
        return Data([0x02]) + asn1Length(trimmed.count) + trimmed
    }

    private static func asn1Sequence(_ content: Data) -> Data {
        Data([0x30]) + asn1Length(content.count) + content
    }

    // MARK: - JD JcapCodec (Modified XXTEA + Base64URL)

    private static let jcapDelta: UInt32 = 0x9E3779B9
    private static let jcapKeyStr = "E736B80A35290F193C2034A8021CC63B"

    static func jcapRandom(_ n: Int) -> String {
        guard n > 0 else { return "" }
        let chars = Array("0123456789abcdefghijklmnopqrstuvwxyz")
        return String((0..<n).map { _ in chars[Int.random(in: 0..<35)] })
    }

    static func jcapPad(_ value: String, width: Int) -> String {
        if value.count >= width { return value }
        return String(repeating: "0", count: width - value.count) + value
    }

    static func jcapEncrypt(_ plaintext: String) -> String {
        let bytes = Array(plaintext.utf8)
        let keyBytes = Array(jcapKeyStr.utf8)
        var v = toUInt32Array(bytes, includeLength: true)
        let k = toUInt32Array(keyBytes, includeLength: false)
        let n = v.count
        if n >= 2 {
            let rounds = 6 + 52 / n
            var z = v[n - 1]
            var sum: UInt32 = 0
            for _ in 0..<rounds {
                sum = sum &+ jcapDelta
                let e = (sum >> 2) & 3
                for p in 0..<(n - 1) {
                    let y = v[p + 1]
                    let nv = v[p] &+ jcapMX(sum: sum, y: y, z: z, p: p, e: e, k: k)
                    v[p] = nv
                    z = nv
                }
                let y = v[0]
                let nv = v[n - 1] &+ jcapMX(sum: sum, y: y, z: z, p: n - 1, e: e, k: k)
                v[n - 1] = nv
                z = nv
            }
        }
        var out = Data(capacity: v.count * 4)
        for word in v {
            out.append(UInt8(word & 0xFF))
            out.append(UInt8((word >> 8) & 0xFF))
            out.append(UInt8((word >> 16) & 0xFF))
            out.append(UInt8((word >> 24) & 0xFF))
        }
        return out.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func jcapMX(sum: UInt32, y: UInt32, z: UInt32, p: Int, e: UInt32, k: [UInt32]) -> UInt32 {
        let keyIdx = Int((UInt32(p) & 3) ^ e) % max(1, k.count)
        let base = (((z >> 5) ^ (y << 2)) &+ ((y >> 3) ^ (z << 4)))
            ^ ((sum ^ y) &+ (k[keyIdx] ^ z))
        let extra = ((y >> 2) ^ (z << 2))
            &+ (((sum >> 3) & 63) ^ (((z &+ y) >> 1) & 63))
        return base ^ extra
    }

    private static func toUInt32Array(_ bytes: [UInt8], includeLength: Bool) -> [UInt32] {
        let len = bytes.count
        let n = (len + 3) / 4
        var out = [UInt32](repeating: 0, count: includeLength ? n + 1 : n)
        for i in 0..<len {
            out[i >> 2] |= UInt32(bytes[i]) << UInt32((i & 3) * 8)
        }
        if includeLength {
            out[n] = UInt32(len)
        }
        return out
    }
}
