import CryptoKit
import Foundation

enum EFISigner {
    enum Failure: Error {
        case message(String)
    }

    /// Signiert eine Datei im Speicher und prüft Firmware-Hash und Signatur, bevor irgendetwas zurückgegeben wird.
    static func signAndVerify(_ original: Data, identity: X509.Identity, keyPEM: URL, certPEM: URL) throws -> Data {
        guard PEFile.isPE(original) else { throw Failure.message("keine EFI-Datei") }
        let prepared = try PEFile.prepare(original)
        try preserveAppleTrailer(original: original, prepared: prepared)
        let digest = try PEFile.edk2Digest(prepared)
        let pkcs7 = try Authenticode.sign(digest: digest, identity: identity, keyPEM: keyPEM)
        let signed = try PEFile.addSignature(prepared, pkcs7: pkcs7)
        try verify(signed, expectedDigest: digest, certPEM: certPEM)
        try preserveAppleTrailer(original: original, prepared: signed)
        return signed
    }

    static func verify(_ signed: Data, expectedDigest: Data? = nil, certPEM: URL) throws {
        let digest = try PEFile.edk2Digest(signed)
        if let expectedDigest, digest != expectedDigest {
            throw Failure.message("Firmware-Hash hat sich geändert")
        }
        let embedded = try PEFile.embeddedDigest(signed)
        guard digest == embedded else {
            throw Failure.message("Signatur passt nicht zum Firmware-Hash")
        }
        try verifyRSA(signed, certPEM: certPEM)
    }

    /// boot.efi trägt hinter den Sektionen einen Apple-Trailer. Der 8-Byte-Stub ist keine Authenticode-Signatur und muss bleiben.
    static func preserveAppleTrailer(original: Data, prepared: Data) throws {
        guard let pe = try? PEFile.peOffset(original) else { return }
        let opt = pe + 24
        guard opt + 152 <= original.count else { return }
        let certOff = Int(try PEFile.readU32(original, opt + 144))
        let certSz = Int(try PEFile.readU32(original, opt + 148))
        guard certSz > 0, certSz < 16, certOff > 0, certOff + certSz <= original.count else { return }
        let trailer = original.subdata(in: certOff..<original.count)
        guard prepared.count >= certOff + trailer.count else {
            throw Failure.message("boot.efi Trailer fehlt")
        }
        let kept = prepared.subdata(in: certOff..<(certOff + trailer.count))
        guard kept == trailer else {
            throw Failure.message("boot.efi Trailer verändert")
        }
    }

    private static func verifyRSA(_ signed: Data, certPEM: URL) throws {
        let pe = try PEFile.peOffset(signed)
        let opt = pe + 24
        let certOff = Int(try PEFile.readU32(signed, opt + 144))
        let certSz = Int(try PEFile.readU32(signed, opt + 148))
        let pkcs7 = signed.subdata(in: (certOff + 8)..<(certOff + certSz))
        let parsed = try PKCS7.parse(pkcs7)
        let attrsHash = Data(SHA256.hash(data: parsed.attributesSet))
        try RSA.verifySHA256Digest(attrsHash, signature: parsed.signature, certPEM: certPEM)
        let spcHash = Data(SHA256.hash(data: parsed.spcBody))
        guard parsed.messageDigest == spcHash else {
            throw Failure.message("Attribut-Hash stimmt nicht")
        }
    }
}

enum PKCS7 {
    struct Parsed {
        var spcBody: Data
        var attributesSet: Data
        var messageDigest: Data
        var signature: Data
    }

    static func parse(_ pkcs7: Data) throws -> Parsed {
        var reader = DERReader(data: pkcs7)
        let contentInfo = try reader.readTLV()
        var ci = DERReader(data: contentInfo.body)
        _ = try ci.readTLV()
        let wrapped = try ci.readTLV()
        var signedWrap = DERReader(data: wrapped.body)
        let signed = try signedWrap.readTLV()
        var sd = DERReader(data: signed.body)
        _ = try sd.readTLV()
        _ = try sd.readTLV()
        let content = try sd.readTLV()
        var contentReader = DERReader(data: content.body)
        _ = try contentReader.readTLV()
        let spcWrap = try contentReader.readTLV()
        var spcReader = DERReader(data: spcWrap.body)
        let spc = try spcReader.readTLV()

        var next = try sd.readTLV()
        if next.tag == 0xA0 {
            next = try sd.readTLV()
        }
        guard next.tag == 0x31 else { throw AuthenticodeError.badSignature }
        var setReader = DERReader(data: next.body)
        let signer = try setReader.readTLV()
        var si = DERReader(data: signer.body)
        _ = try si.readTLV()
        _ = try si.readTLV()
        _ = try si.readTLV()
        let attrs = try si.readTLV()
        guard attrs.tag == 0xA0 else { throw AuthenticodeError.badSignature }
        _ = try si.readTLV()
        let signature = try si.readTLV()
        guard signature.tag == 0x04 else { throw AuthenticodeError.badSignature }

        let attributesSet = DER.tag(0x31, attrs.body)
        let messageDigest = try findMessageDigest(attrs.body)
        return Parsed(
            spcBody: spc.body,
            attributesSet: attributesSet,
            messageDigest: messageDigest,
            signature: signature.body
        )
    }

    private static func findMessageDigest(_ attrsBody: Data) throws -> Data {
        var reader = DERReader(data: attrsBody)
        while reader.offset < attrsBody.count {
            let attr = try reader.readTLV()
            var body = DERReader(data: attr.body)
            let oid = try body.readTLV()
            let values = try body.readTLV()
            if oid.raw == DER.oid("1.2.840.113549.1.9.4") {
                var valueReader = DERReader(data: values.body)
                let digest = try valueReader.readTLV()
                guard digest.tag == 0x04 else { throw AuthenticodeError.badSignature }
                return digest.body
            }
        }
        throw AuthenticodeError.badSignature
    }
}
