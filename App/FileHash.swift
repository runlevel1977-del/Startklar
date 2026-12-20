import CryptoKit
import Foundation

enum FileHash {
    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256(of url: URL) throws -> String {
        sha256(try Data(contentsOf: url))
    }
}
