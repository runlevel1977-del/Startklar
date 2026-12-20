import CryptoKit
import Foundation

enum AuthenticodeError: Error {
    case badSignature
    case digestMismatch
}

enum Authenticode {
    static func spc(digest: Data) -> Data {
        let obsolete = DER.utf16BE("<<<Obsolete>>>")
        let unicode = DER.implicit(0, constructed: false, obsolete)
        let fileString = DER.implicit(2, constructed: true, unicode)
        let fileLink = DER.implicit(0, constructed: true, fileString)
        let flags = DER.bitString(Data())
        let peImage = DER.sequence([flags, fileLink])
        let attribute = DER.sequence([
            DER.oid("1.3.6.1.4.1.311.2.1.15"),
            peImage
        ])
        let digestInfo = DER.sequence([
            DER.sequence([DER.oid("2.16.840.1.101.3.4.2.1"), DER.null()]),
            DER.octetString(digest)
        ])
        return DER.sequence([attribute, digestInfo])
    }

    static func spcDigest(fromPKCS7 pkcs7: Data) throws -> Data {
        var reader = DERReader(data: pkcs7)
        let contentInfo = try reader.readTLV()
        var ci = DERReader(data: contentInfo.body)
        _ = try ci.readTLV()
        let wrapped = try ci.readTLV()
        var signedWrap = DERReader(data: wrapped.body)
        let signed = try signedWrap.readTLV()
        var sd = DERReader(data: signed.body)
        _ = try sd.readTLV() // version
        _ = try sd.readTLV() // digestAlgorithms
        let content = try sd.readTLV()
        var contentReader = DERReader(data: content.body)
        _ = try contentReader.readTLV()
        let spcWrap = try contentReader.readTLV()
        var spcReader = DERReader(data: spcWrap.body)
        let spc = try spcReader.readTLV()
        var spcBody = DERReader(data: spc.body)
        _ = try spcBody.readTLV()
        let digestInfo = try spcBody.readTLV()
        var digestReader = DERReader(data: digestInfo.body)
        _ = try digestReader.readTLV()
        let digest = try digestReader.readTLV()
        guard digest.tag == 0x04, digest.body.count == 32 else { throw AuthenticodeError.badSignature }
        return digest.body
    }

    static func sign(digest: Data, identity: X509.Identity, keyPEM: URL) throws -> Data {
        let spc = spc(digest: digest)
        let spcHash = Data(SHA256.hash(data: spcContentBytes(spc)))

        let contentType = attribute(
            oid: "1.2.840.113549.1.9.3",
            value: DER.oid("1.3.6.1.4.1.311.2.1.4")
        )
        let signingTime = attribute(
            oid: "1.2.840.113549.1.9.5",
            value: DER.utcTime(Date())
        )
        let statement = attribute(
            oid: "1.3.6.1.4.1.311.2.1.11",
            value: DER.sequence([DER.oid("1.3.6.1.4.1.311.2.1.21")])
        )
        let messageDigest = attribute(
            oid: "1.2.840.113549.1.9.4",
            value: DER.octetString(spcHash)
        )
        let attrsSet = DER.set([contentType, signingTime, statement, messageDigest])
        let attrsHash = Data(SHA256.hash(data: attrsSet))
        let signature = try RSA.signSHA256Digest(attrsHash, keyPEM: keyPEM)

        var attrsBody = Data()
        // SignerInfo trägt authenticatedAttributes als [0] IMPLICIT, Hash und Signatur gelten für SET OF.
        var setReader = DERReader(data: attrsSet)
        let setTLV = try setReader.readTLV()
        attrsBody = setTLV.body
        let authenticated = DER.implicit(0, constructed: true, attrsBody)

        let issuerSerial = DER.sequence([
            identity.issuer,
            DER.integer(identity.serial)
        ])
        let signerInfo = DER.sequence([
            DER.integer(1),
            issuerSerial,
            DER.sequence([DER.oid("2.16.840.1.101.3.4.2.1"), DER.null()]),
            authenticated,
            DER.sequence([DER.oid("1.2.840.113549.1.1.1"), DER.null()]),
            DER.octetString(signature)
        ])

        let signedData = DER.sequence([
            DER.integer(1),
            DER.set([DER.sequence([DER.oid("2.16.840.1.101.3.4.2.1"), DER.null()])]),
            DER.sequence([
                DER.oid("1.3.6.1.4.1.311.2.1.4"),
                DER.implicit(0, constructed: true, spc)
            ]),
            DER.implicit(0, constructed: true, identity.der),
            DER.set([signerInfo])
        ])

        return DER.sequence([
            DER.oid("1.2.840.113549.1.7.2"),
            DER.implicit(0, constructed: true, signedData)
        ])
    }

    /// winsign hasht den SPC-Inhalt ohne den äußeren SEQUENCE-Header.
    private static func spcContentBytes(_ spc: Data) -> Data {
        var reader = DERReader(data: spc)
        guard let tlv = try? reader.readTLV() else { return spc }
        return tlv.body
    }

    private static func attribute(oid: String, value: Data) -> Data {
        DER.sequence([DER.oid(oid), DER.set([value])])
    }
}

enum RSA {
    static func signSHA256Digest(_ digest: Data, keyPEM: URL) throws -> Data {
        let prefix = Data([
            0x30, 0x31, 0x30, 0x0D, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01,
            0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20
        ])
        let info = FileManager.default.temporaryDirectory.appendingPathComponent("startklar-di-\(UUID().uuidString).bin")
        let sig = FileManager.default.temporaryDirectory.appendingPathComponent("startklar-sig-\(UUID().uuidString).bin")
        defer {
            try? FileManager.default.removeItem(at: info)
            try? FileManager.default.removeItem(at: sig)
        }
        try (prefix + digest).write(to: info, options: .atomic)
        var result = Shell.run("/usr/bin/openssl", [
            "pkeyutl", "-sign", "-inkey", keyPEM.path, "-in", info.path, "-out", sig.path
        ])
        if result.status != 0 {
            result = Shell.run("/usr/bin/openssl", [
                "rsautl", "-sign", "-inkey", keyPEM.path, "-in", info.path, "-out", sig.path
            ])
        }
        guard result.status == 0, let data = try? Data(contentsOf: sig), data.count >= 256, data.count % 128 == 0 else {
            throw AuthenticodeError.badSignature
        }
        return data
    }

    static func verifySHA256Digest(_ digest: Data, signature: Data, certPEM: URL) throws {
        let prefix = Data([
            0x30, 0x31, 0x30, 0x0D, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01,
            0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20
        ])
        let info = FileManager.default.temporaryDirectory.appendingPathComponent("startklar-vi-\(UUID().uuidString).bin")
        let sig = FileManager.default.temporaryDirectory.appendingPathComponent("startklar-vs-\(UUID().uuidString).bin")
        let pub = FileManager.default.temporaryDirectory.appendingPathComponent("startklar-pub-\(UUID().uuidString).pem")
        defer {
            try? FileManager.default.removeItem(at: info)
            try? FileManager.default.removeItem(at: sig)
            try? FileManager.default.removeItem(at: pub)
        }
        try signature.write(to: sig, options: .atomic)
        let pubResult = Shell.run("/usr/bin/openssl", ["x509", "-in", certPEM.path, "-pubkey", "-noout"])
        guard pubResult.status == 0, !pubResult.stdout.isEmpty else { throw AuthenticodeError.badSignature }
        try pubResult.stdout.write(to: pub, options: .atomic)
        var result = Shell.run("/usr/bin/openssl", [
            "pkeyutl", "-verifyrecover", "-pubin", "-inkey", pub.path, "-in", sig.path, "-out", info.path
        ])
        if result.status != 0 {
            result = Shell.run("/usr/bin/openssl", [
                "rsautl", "-verify", "-pubin", "-inkey", pub.path, "-in", sig.path, "-out", info.path
            ])
        }
        guard result.status == 0, let recovered = try? Data(contentsOf: info), recovered == prefix + digest else {
            throw AuthenticodeError.badSignature
        }
    }
}
