import CryptoKit
import Foundation

enum PEError: Error {
    case notPE
    case notPE32Plus
    case truncated
    case overlap
}

/// PE32+ Hilfen. Der Firmware-Hash folgt EDK2 HashPeImage, nicht dem linearen Authenticode-Hash.
enum PEFile {
    static func isPE(_ data: Data) -> Bool {
        data.count >= 64 && data[0] == 0x4D && data[1] == 0x5A
    }

    static func peOffset(_ data: Data) throws -> Int {
        guard data.count >= 64 else { throw PEError.truncated }
        let offset = Int(try readU32(data, 0x3C))
        guard offset > 0, offset + 24 < data.count else { throw PEError.truncated }
        guard data[offset] == 0x50, data[offset + 1] == 0x45, data[offset + 2] == 0, data[offset + 3] == 0 else {
            throw PEError.notPE
        }
        return offset
    }

    /// Entfernt eine echte Authenticode-Signatur. Ein 8-Byte-Apple-Stub und der Trailer von boot.efi bleiben.
    static func prepare(_ data: Data) throws -> Data {
        var raw = data
        if let end = authenticodeEnd(data) {
            raw = data.subdata(in: 0..<end)
        }
        let pe = try peOffset(raw)
        let opt = pe + 24
        guard opt + 152 <= raw.count else { throw PEError.truncated }
        guard try readU16(raw, opt) == 0x20B else { throw PEError.notPE32Plus }
        writeU32(&raw, opt + 144, 0)
        writeU32(&raw, opt + 148, 0)
        let pad = (8 - (raw.count % 8)) % 8
        if pad > 0 {
            raw.append(Data(repeating: 0, count: pad))
        }
        return raw
    }

    static func authenticodeEnd(_ data: Data) -> Int? {
        guard let pe = try? peOffset(data) else { return nil }
        let opt = pe + 24
        guard opt + 152 <= data.count else { return nil }
        guard let certOffValue = try? readU32(data, opt + 144),
              let certSzValue = try? readU32(data, opt + 148) else { return nil }
        let certOff = Int(certOffValue)
        let certSz = Int(certSzValue)
        guard certSz >= 16, certOff > 0, certOff + certSz <= data.count else { return nil }
        guard let dwLenValue = try? readU32(data, certOff),
              let revision = try? readU16(data, certOff + 4),
              let certType = try? readU16(data, certOff + 6) else { return nil }
        let dwLen = Int(dwLenValue)
        if revision == 0x0200, certType == 0x0002, dwLen == certSz {
            return certOff
        }
        return nil
    }

    /// EDK2 / Firmware-Hash: Header ohne Checksumme und Security Directory, dann Sektionen nach Dateilage.
    /// Lücken zwischen Sektionen werden nur über den Extra-Bereich nach SumOfBytesHashed erfasst.
    static func edk2Digest(_ data: Data) throws -> Data {
        let pe = try peOffset(data)
        let opt = pe + 24
        guard try readU16(data, opt) == 0x20B else { throw PEError.notPE32Plus }
        let checksumOff = opt + 64
        let sizeOfHeaders = Int(try readU32(data, opt + 60))
        let certEntry = opt + 144
        let certSz = Int(try readU32(data, certEntry + 4))
        let nsec = Int(try readU16(data, pe + 6))
        let optsz = Int(try readU16(data, pe + 20))
        let rvaCount = Int(try readU32(data, opt + 108))
        guard rvaCount >= 5 else { throw PEError.truncated }
        guard sizeOfHeaders <= data.count, certEntry + 8 <= data.count else { throw PEError.truncated }

        var hasher = SHA256()
        hasher.update(data: data.subdata(in: 0..<checksumOff))
        hasher.update(data: data.subdata(in: (checksumOff + 4)..<certEntry))
        hasher.update(data: data.subdata(in: (certEntry + 8)..<sizeOfHeaders))

        var sections: [(ptr: Int, size: Int)] = []
        let sec = opt + optsz
        for index in 0..<nsec {
            let entry = sec + 40 * index
            guard entry + 24 <= data.count else { throw PEError.truncated }
            let rawSize = Int(try readU32(data, entry + 16))
            let rawPtr = Int(try readU32(data, entry + 20))
            sections.append((rawPtr, rawSize))
        }
        sections.sort { $0.ptr < $1.ptr }

        var summed = sizeOfHeaders
        for section in sections where section.size > 0 {
            guard section.ptr >= 0, section.ptr + section.size <= data.count else { throw PEError.truncated }
            hasher.update(data: data.subdata(in: section.ptr..<(section.ptr + section.size)))
            summed += section.size
        }
        if data.count > summed {
            let extra = data.count - certSz - summed
            if extra < 0 { throw PEError.overlap }
            if extra > 0 {
                hasher.update(data: data.subdata(in: summed..<(summed + extra)))
            }
        }
        return Data(hasher.finalize())
    }

    static func embeddedDigest(_ data: Data) throws -> Data {
        let pe = try peOffset(data)
        let opt = pe + 24
        let certOff = Int(try readU32(data, opt + 144))
        let certSz = Int(try readU32(data, opt + 148))
        guard certSz > 8, certOff > 0, certOff + certSz <= data.count else { throw PEError.truncated }
        let pkcs7 = data.subdata(in: (certOff + 8)..<(certOff + certSz))
        return try Authenticode.spcDigest(fromPKCS7: pkcs7)
    }

    static func addSignature(_ image: Data, pkcs7: Data) throws -> Data {
        var file = image
        let pe = try peOffset(file)
        let opt = pe + 24
        var cert = Data()
        let size = pkcs7.count + 8
        appendU32(&cert, UInt32(size))
        appendU16(&cert, 0x0200)
        appendU16(&cert, 0x0002)
        cert.append(pkcs7)
        let pad = (8 - (cert.count % 8)) % 8
        if pad > 0 {
            cert.append(Data(repeating: 0, count: pad))
        }
        writeU32Prefix(&cert, UInt32(cert.count))

        let certOff = file.count
        writeU32(&file, opt + 144, UInt32(certOff))
        writeU32(&file, opt + 148, UInt32(cert.count))
        file.append(cert)
        let checksum = peChecksum(file, checksumOffset: opt + 64)
        writeU32(&file, opt + 64, checksum)
        return file
    }

    static func peChecksum(_ data: Data, checksumOffset: Int) -> UInt32 {
        var checksum: UInt32 = 0
        var size = 0
        var index = 0
        var bytes = Array(data)
        if bytes.count % 2 == 1 { bytes.append(0) }
        while index < bytes.count {
            let value: UInt32
            if size == checksumOffset || size == checksumOffset + 2 {
                value = 0
            } else {
                value = UInt32(bytes[index]) | (UInt32(bytes[index + 1]) << 8)
            }
            checksum += value
            checksum = 0xFFFF & (checksum + (checksum >> 16))
            size += 2
            index += 2
        }
        checksum = 0xFFFF & (checksum + (checksum >> 16))
        checksum += UInt32(data.count)
        return checksum
    }

    static func readU16(_ data: Data, _ offset: Int) throws -> UInt16 {
        guard offset >= 0, offset + 2 <= data.count else { throw PEError.truncated }
        return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    static func readU32(_ data: Data, _ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { throw PEError.truncated }
        return UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func writeU32Prefix(_ data: inout Data, _ value: UInt32) {
        data[0] = UInt8(value & 0xFF)
        data[1] = UInt8((value >> 8) & 0xFF)
        data[2] = UInt8((value >> 16) & 0xFF)
        data[3] = UInt8((value >> 24) & 0xFF)
    }

    static func writeU32(_ data: inout Data, _ offset: Int, _ value: UInt32) {
        data[offset] = UInt8(value & 0xFF)
        data[offset + 1] = UInt8((value >> 8) & 0xFF)
        data[offset + 2] = UInt8((value >> 16) & 0xFF)
        data[offset + 3] = UInt8((value >> 24) & 0xFF)
    }

    private static func appendU16(_ data: inout Data, _ value: UInt16) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }

    private static func appendU32(_ data: inout Data, _ value: UInt32) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }
}
