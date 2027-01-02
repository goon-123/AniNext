import Foundation
#if canImport(CryptoKit) && canImport(Security)
import CryptoKit
import Security
#endif

/// The signature inside an Android package (APK Signature Scheme v2). It
/// covers every byte of the file, so a package that passes is the one the
/// owner of the key made.
struct MangaPackageSignature {
    enum Hash { case sha256, sha512 }
    struct Signer {
        /// The exact bytes the signature is over.
        let signed: Data
        let certificate: Data
        let digests: [(algorithm: UInt32, value: Data)]
        let signatures: [(algorithm: UInt32, value: Data)]
    }
    let signers: [Signer]
    /// The file without its signature block; the last one with the address the
    /// directory would have without it.
    let sections: [Data]

    init(_ package: Data) throws {
        let data = Data(package)
        func bad() -> MangaExtensionError { .signatureMismatch }
        // The zip's end record: fixed size, then a comment of up to 64 KB.
        guard data.count > 22 + 32 else { throw bad() }
        var end: Int?
        for offset in stride(from: data.count - 22, through: max(0, data.count - 22 - 65_535), by: -1)
        where data[offset] == 0x50 && data[offset + 1] == 0x4b && data[offset + 2] == 5 && data[offset + 3] == 6 {
            guard data.number(offset + 20, 2) == UInt64(data.count - offset - 22) else { continue }
            end = offset; break
        }
        guard let end, let address = data.number(end + 16, 4) else { throw bad() }
        let directory = Int(address)
        guard directory > 32, directory <= end, data[(directory - 16)..<directory] == Data("APK Sig Block 42".utf8),
              let length = data.number(directory - 24, 8), length >= 24, length <= UInt64(directory - 8) else { throw bad() }
        let start = directory - Int(length) - 8
        guard data.number(start, 8) == length else { throw bad() }

        var pairs = data.subdata(in: (start + 8)..<(directory - 24)), found: Data?
        while !pairs.isEmpty {
            guard let size = pairs.number(0, 8), size >= 4, size <= UInt64(pairs.count - 8), let id = pairs.number(8, 4) else { throw bad() }
            if id == 0x7109_871a { found = pairs.subdata(in: 12..<(8 + Int(size))) }
            pairs = pairs.subdata(in: (8 + Int(size))..<pairs.count)
        }
        guard var block = found else { throw bad() }
        signers = try block.takeList().map { item in
            var signer = item
            let signed = try signer.take()
            let signatures = try signer.takeList().map(Self.numbered)
            var content = signed
            let digests = try content.takeList().map(Self.numbered)
            guard let certificate = try content.takeList().first else { throw bad() }
            return Signer(signed: signed, certificate: certificate, digests: digests, signatures: signatures)
        }
        var tail = data.subdata(in: end..<data.count)
        withUnsafeBytes(of: UInt32(start).littleEndian) { tail.replaceSubrange(16..<20, with: $0) }
        sections = [data.subdata(in: 0..<start), data.subdata(in: directory..<end), tail]
    }
    private static func numbered(_ item: Data) throws -> (algorithm: UInt32, value: Data) {
        guard let algorithm = item.number(0, 4) else { throw MangaExtensionError.signatureMismatch }
        var rest = item.subdata(in: 4..<item.count)
        return (UInt32(algorithm), try rest.take())
    }

    /// One digest of the whole file: of the digests of its pieces of up to 1 MB.
    func contentDigest(_ hash: (Data) -> Data) -> Data {
        var digests = Data(), count: UInt32 = 0
        for section in sections {
            var offset = 0
            while offset < section.count {
                let next = min(offset + 1_048_576, section.count)
                digests.append(hash(Self.prefixed(0xa5, UInt32(next - offset)) + section.subdata(in: offset..<next)))
                count += 1; offset = next
            }
        }
        return hash(Self.prefixed(0x5a, count) + digests)
    }
    private static func prefixed(_ mark: UInt8, _ number: UInt32) -> Data {
        Data([mark]) + withUnsafeBytes(of: number.littleEndian) { Data($0) }
    }
    static func hash(_ algorithm: UInt32) -> Hash? {
        switch algorithm {
        case 0x0101, 0x0103, 0x0201: return .sha256
        case 0x0102, 0x0104, 0x0202: return .sha512
        default: return nil
        }
    }

    /// The package's SHA-256, once its signature is the given key's and fits its content.
    static func verify(_ package: Data, signingKey: String) throws -> String {
        #if canImport(CryptoKit) && canImport(Security)
        let file = try Self(package)
        let hex = { (data: Data) in SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
        guard let signer = file.signers.first(where: { hex($0.certificate) == signingKey }),
              let certificate = SecCertificateCreateWithData(nil, signer.certificate as CFData),
              let key = SecCertificateCopyKey(certificate) else { throw MangaExtensionError.signatureMismatch }
        let methods: [UInt32: SecKeyAlgorithm] = [
            0x0101: .rsaSignatureMessagePSSSHA256, 0x0102: .rsaSignatureMessagePSSSHA512,
            0x0103: .rsaSignatureMessagePKCS1v15SHA256, 0x0104: .rsaSignatureMessagePKCS1v15SHA512,
            0x0201: .ecdsaSignatureMessageX962SHA256, 0x0202: .ecdsaSignatureMessageX962SHA512]
        for signature in signer.signatures {
            guard let method = methods[signature.algorithm], let hash = hash(signature.algorithm),
                  let digest = signer.digests.first(where: { $0.algorithm == signature.algorithm })?.value,
                  SecKeyVerifySignature(key, method, signer.signed as CFData, signature.value as CFData, nil) else { continue }
            let content = file.contentDigest { hash == .sha256 ? Data(SHA256.hash(data: $0)) : Data(SHA512.hash(data: $0)) }
            guard content == digest else { throw MangaExtensionError.signatureMismatch }
            return hex(package)
        }
        #endif
        throw MangaExtensionError.signatureMismatch
    }
}

private extension Data {
    /// A little-endian number; these values start at index 0.
    func number(_ offset: Int, _ size: Int) -> UInt64? {
        guard offset >= 0, offset + size <= count else { return nil }
        return (0..<size).reduce(0) { $0 | UInt64(self[offset + $1]) << ($1 * 8) }
    }
    /// The next piece, which begins with its length.
    mutating func take() throws -> Data {
        guard let length = number(0, 4), length <= UInt64(count - 4) else { throw MangaExtensionError.signatureMismatch }
        let end = 4 + Int(length)
        defer { self = subdata(in: end..<count) }
        return subdata(in: 4..<end)
    }
    mutating func takeList() throws -> [Data] {
        var list = try take(), items: [Data] = []
        while !list.isEmpty { items.append(try list.take()) }
        return items
    }
}
