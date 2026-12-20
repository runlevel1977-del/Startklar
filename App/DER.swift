import Foundation

enum DER {
    static func length(_ count: Int) -> Data {
        if count < 128 { return Data([UInt8(count)]) }
        var value = count
        var bytes: [UInt8] = []
        while value > 0 {
            bytes.insert(UInt8(value & 0xFF), at: 0)
            value >>= 8
        }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }

    static func tag(_ tag: UInt8, _ body: Data) -> Data {
        var out = Data([tag])
        out.append(length(body.count))
        out.append(body)
        return out
    }

    static func sequence(_ parts: [Data]) -> Data {
        tag(0x30, parts.reduce(into: Data()) { $0.append($1) })
    }

    static func set(_ parts: [Data]) -> Data {
        let sorted = parts.sorted { $0.lexicographicallyPrecedes($1) }
        return tag(0x31, sorted.reduce(into: Data()) { $0.append($1) })
    }

    static func implicit(_ number: UInt8, constructed: Bool, _ body: Data) -> Data {
        let tag: UInt8 = 0x80 | (constructed ? 0x20 : 0x00) | number
        return self.tag(tag, body)
    }

    static func integer(_ value: Data) -> Data {
        var bytes = Array(value)
        while bytes.count > 1, bytes[0] == 0, bytes[1] & 0x80 == 0 {
            bytes.removeFirst()
        }
        if bytes.isEmpty { bytes = [0] }
        if bytes[0] & 0x80 != 0 { bytes.insert(0, at: 0) }
        return tag(0x02, Data(bytes))
    }

    static func integer(_ value: Int) -> Data {
        var number = value
        var bytes: [UInt8] = []
        repeat {
            bytes.insert(UInt8(number & 0xFF), at: 0)
            number >>= 8
        } while number > 0
        return integer(Data(bytes))
    }

    static func oid(_ dotted: String) -> Data {
        let parts = dotted.split(separator: ".").compactMap { Int($0) }
        precondition(parts.count >= 2)
        var body = Data([UInt8(parts[0] * 40 + parts[1])])
        for part in parts.dropFirst(2) {
            body.append(contentsOf: base128(part))
        }
        return tag(0x06, body)
    }

    static func null() -> Data { Data([0x05, 0x00]) }

    static func octetString(_ data: Data) -> Data { tag(0x04, data) }

    static func utf16BE(_ text: String) -> Data {
        var body = Data()
        for unit in text.utf16 {
            body.append(UInt8(unit >> 8))
            body.append(UInt8(unit & 0xFF))
        }
        return body
    }

    static func utcTime(_ date: Date) -> Data {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyMMddHHmmss'Z'"
        return tag(0x17, Data(formatter.string(from: date).utf8))
    }

    static func bitString(_ data: Data, unused: UInt8 = 0) -> Data {
        var body = Data([unused])
        body.append(data)
        return tag(0x03, body)
    }

    private static func base128(_ value: Int) -> [UInt8] {
        var number = value
        var bytes: [UInt8] = [UInt8(number & 0x7F)]
        number >>= 7
        while number > 0 {
            bytes.insert(UInt8(0x80 | (number & 0x7F)), at: 0)
            number >>= 7
        }
        return bytes
    }
}

struct DERReader {
    let data: Data
    var offset: Int = 0

    mutating func readTLV() throws -> (tag: UInt8, body: Data, raw: Data) {
        let start = offset
        guard offset < data.count else { throw DERError.truncated }
        let tag = data[offset]
        offset += 1
        let length = try readLength()
        guard offset + length <= data.count else { throw DERError.truncated }
        let body = data.subdata(in: offset..<(offset + length))
        offset += length
        return (tag, body, data.subdata(in: start..<offset))
    }

    mutating func readLength() throws -> Int {
        guard offset < data.count else { throw DERError.truncated }
        let first = data[offset]
        offset += 1
        if first & 0x80 == 0 { return Int(first) }
        let count = Int(first & 0x7F)
        guard count > 0, count <= 4, offset + count <= data.count else { throw DERError.truncated }
        var value = 0
        for _ in 0..<count {
            value = (value << 8) | Int(data[offset])
            offset += 1
        }
        return value
    }
}

enum DERError: Error {
    case truncated
    case unexpected
}

enum X509 {
    struct Identity {
        var der: Data
        var issuer: Data
        var serial: Data
    }

    static func parse(_ der: Data) throws -> Identity {
        var reader = DERReader(data: der)
        let cert = try reader.readTLV()
        guard cert.tag == 0x30 else { throw DERError.unexpected }
        var certReader = DERReader(data: cert.body)
        let tbs = try certReader.readTLV()
        guard tbs.tag == 0x30 else { throw DERError.unexpected }
        var tbsReader = DERReader(data: tbs.body)
        var first = try tbsReader.readTLV()
        if first.tag == 0xA0 {
            first = try tbsReader.readTLV()
        }
        guard first.tag == 0x02 else { throw DERError.unexpected }
        let serial = first.body
        let signature = try tbsReader.readTLV()
        guard signature.tag == 0x30 else { throw DERError.unexpected }
        let issuer = try tbsReader.readTLV()
        guard issuer.tag == 0x30 else { throw DERError.unexpected }
        return Identity(der: der, issuer: issuer.raw, serial: serial)
    }
}
