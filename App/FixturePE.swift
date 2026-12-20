import Foundation

enum FixturePE {
    static func plain() -> Data {
        build(sections: [(ptr: 0x200, size: 0x200, fill: 0x11)], trailer: Data())
    }

    static func gapped() -> Data {
        build(
            sections: [
                (ptr: 0x200, size: 0x200, fill: 0x22),
                (ptr: 0x600, size: 0x200, fill: 0x33)
            ],
            trailer: Data()
        )
    }

    static func bootLike() -> Data {
        var trailer = Data([0x10, 0x08, 0x0B, 0x00, 0x28, 0x02, 0x00, 0x00])
        trailer.append(Data(repeating: 0xA5, count: 552))
        return build(sections: [(ptr: 0x200, size: 0x200, fill: 0x44)], trailer: trailer)
    }

    private static func build(sections: [(ptr: Int, size: Int, fill: UInt8)], trailer: Data) -> Data {
        let fileSize = (sections.map { $0.ptr + $0.size }.max() ?? 0x200) + trailer.count
        var data = Data(repeating: 0, count: fileSize)
        data[0] = 0x4D
        data[1] = 0x5A
        writeU32(&data, 0x3C, 0x80)

        let pe = 0x80
        data[pe] = 0x50
        data[pe + 1] = 0x45
        writeU16(&data, pe + 4, 0x8664)
        writeU16(&data, pe + 6, UInt16(sections.count))
        writeU16(&data, pe + 20, 0x00F0)
        writeU16(&data, pe + 22, 0x0022)

        let opt = pe + 24
        writeU16(&data, opt, 0x020B)
        writeU32(&data, opt + 16, 0x1000)
        writeU32(&data, opt + 20, 0x1000)
        writeU64(&data, opt + 24, 0x100000000)
        writeU32(&data, opt + 32, 0x1000)
        writeU32(&data, opt + 36, 0x200)
        writeU16(&data, opt + 40, 1)
        writeU16(&data, opt + 48, 1)
        writeU32(&data, opt + 56, UInt32(fileSize - trailer.count))
        writeU32(&data, opt + 60, 0x200)
        writeU16(&data, opt + 68, 10)
        writeU32(&data, opt + 108, 16)

        let table = opt + 0xF0
        for (index, section) in sections.enumerated() {
            let entry = table + index * 40
            data[entry] = 0x2E
            data[entry + 1] = 0x74
            writeU32(&data, entry + 8, UInt32(section.size))
            writeU32(&data, entry + 12, UInt32(0x1000 + index * 0x1000))
            writeU32(&data, entry + 16, UInt32(section.size))
            writeU32(&data, entry + 20, UInt32(section.ptr))
            writeU32(&data, entry + 36, 0x60000020)
            for offset in 0..<section.size {
                data[section.ptr + offset] = section.fill
            }
        }

        if !trailer.isEmpty {
            let trailerOff = fileSize - trailer.count
            data.replaceSubrange(trailerOff..<fileSize, with: trailer)
            writeU32(&data, opt + 144, UInt32(trailerOff))
            writeU32(&data, opt + 148, 8)
        }
        return data
    }

    private static func writeU16(_ data: inout Data, _ offset: Int, _ value: UInt16) {
        data[offset] = UInt8(value & 0xFF)
        data[offset + 1] = UInt8((value >> 8) & 0xFF)
    }

    private static func writeU32(_ data: inout Data, _ offset: Int, _ value: UInt32) {
        data[offset] = UInt8(value & 0xFF)
        data[offset + 1] = UInt8((value >> 8) & 0xFF)
        data[offset + 2] = UInt8((value >> 16) & 0xFF)
        data[offset + 3] = UInt8((value >> 24) & 0xFF)
    }

    private static func writeU64(_ data: inout Data, _ offset: Int, _ value: UInt64) {
        writeU32(&data, offset, UInt32(value & 0xFFFF_FFFF))
        writeU32(&data, offset + 4, UInt32(value >> 32))
    }
}
