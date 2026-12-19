import CommonCrypto
import CryptoKit
import Foundation

enum PairingCode {
    static let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
    static let length = 8

    static func random() -> String { String((0..<length).map { _ in alphabet.randomElement()! }) }

    static func normalize(_ s: String) -> String { String(s.uppercased().filter(alphabet.contains).prefix(length)) }

    static func masterKey(code: String, salt: Data) -> SymmetricKey {
        var out = [UInt8](repeating: 0, count: 32)
        let saltBytes = [UInt8](salt)
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), code, code.utf8.count,
                                          saltBytes, saltBytes.count,
                                          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 200_000, &out, out.count)
        precondition(status == kCCSuccess)
        return SymmetricKey(data: out)
    }
}

extension Data {
    static func random(_ n: Int) -> Data {
        var g = SystemRandomNumberGenerator()
        return Data((0..<n).map { _ in UInt8.random(in: 0...255, using: &g) })
    }
}

/// 单方向的 AES-GCM，nonce 为递增计数器
struct FrameCipher {
    private let key: SymmetricKey
    private var counter: UInt64 = 0

    init(master: SymmetricKey, serverNonce: Data, clientNonce: Data, info: String) {
        key = HKDF<SHA256>.deriveKey(inputKeyMaterial: master, salt: serverNonce + clientNonce,
                                     info: Data(info.utf8), outputByteCount: 32)
    }

    private mutating func nextNonce() throws -> AES.GCM.Nonce {
        defer { counter += 1 }
        return try AES.GCM.Nonce(data: Data(count: 4) + withUnsafeBytes(of: counter.bigEndian) { Data($0) })
    }

    mutating func seal(_ plain: Data) throws -> Data {
        let box = try AES.GCM.seal(plain, using: key, nonce: nextNonce())
        return box.ciphertext + box.tag
    }

    mutating func open(_ data: Data) throws -> Data {
        guard data.count >= 16 else { throw CryptoKitError.incorrectParameterSize }
        let box = try AES.GCM.SealedBox(nonce: nextNonce(), ciphertext: data.dropLast(16), tag: data.suffix(16))
        return try AES.GCM.open(box, using: key)
    }
}

enum Handshake {
    static let magic = Data("TPAD".utf8)
    static let version: UInt8 = 1
    static let rejected = Data([0xFF])

    static func serverHello(salt: Data, nonce: Data) -> Data { magic + [version] + salt + nonce }
    static func clientHello(nonce: Data) -> Data { magic + [version] + nonce }

    static func parse(_ data: Data, bodyLength: Int) -> Data? {
        guard data.count == 5 + bodyLength, data.prefix(5) == magic + [version] else { return nil }
        return Data(data.dropFirst(5))
    }
}
