import Foundation

enum SelfCheck {
    private static let expectedDigests: [String: String] = [
        "plain": "430be7b3a5222171600171a6e9e3fdd103ce1a223cfce3ca4f9e9daf6d524ca4",
        "gapped": "0e9e8e87dab1f5873dd11681cc7b78dd55c16cd96c5dcd12a3e1c558cc7983c4",
        "bootLike": "5814d56bd61bf9a6e4d7a30ad8f51e1e829e5fb506dad1447d4fa129b19646be"
    ]

    static func run() {
        var failed = false
        func check(_ name: String, _ ok: Bool) {
            print("\(ok ? "ok" : "FAIL") \(name)")
            if !ok { failed = true }
        }

        check("mac", MACAddress.bytes(from: "AA:BB:CC:DD:EE:FF") != nil)
        check("packet", WakeOnLan.packet(bytes: [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]).count == 102)
        check("fat32", USBWriter.isFAT32("MS-DOS FAT32"))
        check("exfat-rejected", !USBWriter.isFAT32("ExFAT"))
        check("truncated-pe", truncatedRejected())

        let before = liveFingerprint()

        let fixtures: [(String, Data)] = [
            ("plain", FixturePE.plain()),
            ("gapped", FixturePE.gapped()),
            ("bootLike", FixturePE.bootLike())
        ]
        check("fixtures", fixtures.allSatisfy { !$0.1.isEmpty })

        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("startklar-selfcheck-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let key = temp.appendingPathComponent("db.key")
        let crt = temp.appendingPathComponent("db.crt")
        let cer = temp.appendingPathComponent("db.cer")
        let created = Shell.run("/usr/bin/openssl", [
            "req", "-new", "-x509", "-newkey", "rsa:2048", "-nodes",
            "-days", "2", "-keyout", key.path, "-out", crt.path,
            "-subj", "/CN=Startklar SelfCheck/"
        ])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: key.path)
        _ = Shell.run("/usr/bin/openssl", ["x509", "-in", crt.path, "-outform", "der", "-out", cer.path])
        check("temp-key", created.status == 0)
        let keyMode = (try? FileManager.default.attributesOfItem(atPath: key.path)[.posixPermissions] as? Int) ?? 0
        check("temp-key-mode", keyMode == 0o600)

        guard let identity = try? X509.parse(Data(contentsOf: cer)) else {
            print("FAIL cert-parse")
            exit(1)
        }
        check("cert-parse", true)

        for (name, original) in fixtures {
            do {
                let prepared = try PEFile.prepare(original)
                let digest = try PEFile.edk2Digest(prepared)
                let hex = digest.map { String(format: "%02x", $0) }.joined()
                if let expected = expectedDigests[name], expected.count == 64 {
                    check("edk2-\(name)", hex == expected)
                } else {
                    print("digest \(name) \(hex)")
                    check("edk2-\(name)", digest.count == 32)
                }
                let signed = try EFISigner.signAndVerify(original, identity: identity, keyPEM: key, certPEM: crt)
                try EFISigner.verify(signed, certPEM: crt)
                let again = try EFISigner.signAndVerify(signed, identity: identity, keyPEM: key, certPEM: crt)
                try EFISigner.verify(again, certPEM: crt)
                let pe = try PEFile.peOffset(signed)
                let certSz = Int(try PEFile.readU32(signed, pe + 24 + 148))
                check("pad-\(name)", certSz > 0 && certSz % 8 == 0)
                if name == "bootLike" {
                    try EFISigner.preserveAppleTrailer(original: original, prepared: signed)
                    check("boot-trailer", true)
                }
                if name == "gapped" {
                    check("gap-signed", true)
                }
                print("ok sign \(name) \(original.count)->\(signed.count)")
            } catch {
                print("FAIL sign \(name): \(error)")
                failed = true
            }
        }

        let after = liveFingerprint()
        check("live-efi-untouched", before == after)
        if failed { exit(1) }
        print("self-check ok")
    }

    private static func truncatedRejected() -> Bool {
        do {
            _ = try PEFile.edk2Digest(Data([0x4D, 0x5A, 0x00]))
            return false
        } catch {
            return true
        }
    }

    private static func liveFingerprint() -> [String] {
        var marks: [String] = []
        for url in OpenCoreFiles.bootEFIFiles() + RecoveryFiles.bootEFIFiles() {
            if let hash = try? FileHash.sha256(of: url) {
                marks.append("\(url.path)=\(hash)")
            }
        }
        if let partition = EFIMounter.findBootPartition(),
           let mount = partition.mountPoint, !mount.isEmpty {
            let openCore = URL(fileURLWithPath: mount).appendingPathComponent("EFI/OC/OpenCore.efi")
            if let hash = try? FileHash.sha256(of: openCore) {
                marks.append("\(openCore.path)=\(hash)")
            }
        }
        return marks.sorted()
    }
}
