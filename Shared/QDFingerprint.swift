// QDFingerprint.swift — 纯 Swift 稳定哈希（避免 CryptoKit，兼容旧 SDK / 交叉编译）
import Foundation

public enum QDFingerprint {
    /// FNV-1a 64-bit over UTF-8 bytes, hex encoded. Deterministic across runs,
    /// platforms and architectures (unlike Swift's Hasher, which is seeded).
    public static func hex(_ string: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(format: "%016llx", hash)
    }
}
