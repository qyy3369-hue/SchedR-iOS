import Foundation
import Security
import CryptoKit
import CommonCrypto

enum KeychainStore {
    private static let service = "com.schedule.rachelding.ios"

    static func save(_ value: String, forKey key: String) {
        guard let data = value.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attrs as CFDictionary, nil)
    }

    static func load(forKey key: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data,
              let str = String(data: data, encoding: .utf8) else {
            return ""
        }
        return str
    }

    static func delete(forKey key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }
}

enum CryptoHelper {
    static func md5Hex(_ input: String) -> String {
        let data = Data(input.utf8)
        let digest = Insecure.MD5.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func sha256Hex(_ input: String) -> String {
        let data = Data(input.utf8)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// AES-128-CBC + PKCS7 with fixed key/IV, Base64 output (Chaoxing fanyalogin).
    static func aes128CBCEncryptBase64(_ plaintext: String, key: String, iv: String) -> String {
        let plainData = Data(plaintext.utf8)
        let keyData = Data(key.utf8)
        let ivData = Data(iv.utf8)
        let outCapacity = plainData.count + kCCBlockSizeAES128
        var outBytes = [UInt8](repeating: 0, count: outCapacity)
        var numBytesEncrypted: size_t = 0

        let status = plainData.withUnsafeBytes { plainPtr in
            keyData.withUnsafeBytes { keyPtr in
                ivData.withUnsafeBytes { ivPtr in
                    CCCrypt(
                        CCOperation(kCCEncrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionPKCS7Padding),
                        keyPtr.baseAddress, kCCKeySizeAES128,
                        ivPtr.baseAddress,
                        plainPtr.baseAddress, plainData.count,
                        &outBytes, outCapacity,
                        &numBytesEncrypted
                    )
                }
            }
        }
        guard status == kCCSuccess else { return "" }
        return Data(outBytes.prefix(numBytesEncrypted)).base64EncodedString()
    }

    /// URP double-MD5 formula: md5(md5(pw + "{Urp602019}")) + "*" + md5(md5(pw))
    static func urpPasswordHash(_ rawPassword: String) -> String {
        let salt = "{Urp602019}"
        let front = md5Hex(md5Hex(rawPassword + salt))
        let back = md5Hex(md5Hex(rawPassword))
        return "\(front)*\(back)"
    }
}
