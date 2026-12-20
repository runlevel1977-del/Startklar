import Foundation

enum L10n {
    static var language: String {
        let value = ConfigStore.load().language
        return value == "en" ? "en" : "de"
    }

    static var locale: Locale {
        Locale(identifier: language == "en" ? "en_US" : "de_DE")
    }

    static func t(_ key: String) -> String {
        let table = language == "en" ? english : german
        return table[key] ?? german[key] ?? key
    }

    static func status(_ raw: String) -> String {
        if raw.isEmpty { return raw }
        if language == "de" { return raw }
        if let mapped = englishStatus[raw] { return mapped }
        let prefixes: [(String, String)] = [
            ("gemountet: ", "mounted: "),
            ("bereits gemountet: ", "already mounted: "),
            ("gesichert: ", "backed up: "),
            ("geschrieben: ", "written: "),
            ("Unsigniert: ", "Unsigned: "),
            ("Schreiben fehlgeschlagen. Sicherung: ", "Write failed. Backup: "),
            ("Prüfung nach dem Schreiben fehlgeschlagen. Sicherung: ", "Check after writing failed. Backup: "),
            ("fehlt: ", "missing: "),
            ("keine EFI-Datei: ", "not an EFI file: "),
            ("Secure Boot an, ", "Secure Boot on, ")
        ]
        for (germanPrefix, englishPrefix) in prefixes where raw.hasPrefix(germanPrefix) {
            let rest = String(raw.dropFirst(germanPrefix.count))
            return englishPrefix + status(rest)
        }
        return raw
    }

    static func setLanguage(_ language: String) {
        var config = ConfigStore.load()
        config.language = language == "en" ? "en" : "de"
        ConfigStore.save(config)
        Reloader.force()
    }

    private static let german: [String: String] = [
        "tab.devices": "Geräte",
        "tab.secureBoot": "Secure Boot",
        "devices.wake": "Geräte wecken",
        "devices.empty": "Noch kein Gerät eingetragen. Name und MAC-Adresse unten eintragen.",
        "devices.new": "Neues Gerät",
        "devices.namePlaceholder": "Name, zum Beispiel NAS",
        "devices.macPlaceholder": "MAC-Adresse",
        "devices.add": "Gerät hinzufügen",
        "devices.edit": "Bearbeiten",
        "devices.remove": "Entfernen",
        "devices.save": "Speichern",
        "devices.cancel": "Abbrechen",
        "devices.editTitle": "Gerät bearbeiten",
        "devices.macIncomplete": "MAC unvollständig",
        "devices.efiMount": "EFI mounten",
        "devices.launchAtLogin": "Beim Anmelden starten",
        "devices.help": "Rechts schieben weckt das Gerät per Wake-on-LAN. Der Mac muss im selben Netz sein. EFI mounten sucht die Startplatte dieses Macs.",
        "devices.language": "Sprache",
        "widget.empty": "Geräte in Startklar eintragen",
        "widget.backup": "EFI sichern",
        "widget.backupAction": "Sichern",
        "widget.sign": "Signieren",
        "menu.open": "Startklar öffnen",
        "menu.widget": "Widget zeigen",
        "menu.quit": "Beenden",
        "sign.confirmTitle": "Jetzt signieren?",
        "sign.confirmWidget": "Nur signieren, wenn dieses Zertifikat im BIOS steht oder Secure Boot noch aus ist. Nach einem macOS-Update zuerst neu signieren, dann neu starten.",
        "sign.confirmApp": "Nur signieren, wenn dieses Zertifikat im BIOS steht oder Secure Boot noch aus ist. Die App prüft jede Datei vorher an einer Kopie.",
        "secure.intro": "Die App erzeugt den Schlüssel, schreibt nur das Zertifikat auf den Stick und signiert OpenCore erst nach einer Prüfung an Kopien. Der private Schlüssel bleibt auf dem Mac und wird von Time Machine ausgenommen.",
        "secure.updateHint": "Nach einem macOS- oder OpenCore-Update sind die Dateien oft wieder unsigniert. Secure Boot aus lassen oder vor dem nächsten Start neu signieren.",
        "secure.step1": "Schlüssel erzeugen",
        "secure.newKey": "Neuen Schlüssel erzeugen…",
        "secure.makeKey": "Schlüssel erzeugen",
        "secure.step2": "EFI sichern",
        "secure.backup": "Sichern",
        "secure.timeMachine": "Auf Time Machine sichern",
        "secure.noFolder": "kein Ordner",
        "secure.chooseFolder": "Ordner wählen",
        "secure.choose": "Wählen",
        "secure.step3": "Zertifikat auf USB-Stick",
        "secure.writeUSB": "Auf Stick schreiben",
        "secure.usbHint": "Nur FAT32. exFAT wird nicht angenommen. Auf den Stick kommt nur db.cer, nie der private Schlüssel.",
        "secure.step4": "Im BIOS eintragen",
        "secure.biosOff": "Secure Boot dabei aus lassen",
        "secure.bios1": "1. Secure Boot auf Disabled lassen.",
        "secure.bios2": "2. Key Management öffnen.",
        "secure.bios3": "3. Authorized Signatures bzw. db öffnen.",
        "secure.bios4": "4. Append wählen, nicht Replace.",
        "secure.bios5": "5. Stick öffnen, Ordner SecureBoot, Datei db.cer.",
        "secure.bios6": "6. Speichern. Microsoft-Einträge behalten.",
        "secure.biosReplace": "Replace löscht die vorhandenen Schlüssel. Dann startet Windows oft nicht mehr, und der Bildschirm kann schwarz bleiben, weil das Grafikkarten-ROM nicht lädt.",
        "secure.step5": "OpenCore, boot.efi und Recovery signieren",
        "secure.signHint": "Die App signiert zuerst Kopien. Nur wenn der Firmware-Hash stimmt, schreibt sie die echten Dateien und stellt bei einem Fehler die alten Dateien wieder her.",
        "secure.step6": "Secure Boot einschalten",
        "secure.afterDone": "erst nach „fertig, neu starten“",
        "secure.enableHint": "Im BIOS Secure Boot auf Enabled, Modus Custom. Wenn der Rechner stehen bleibt: Secure Boot wieder aus, dann in Startklar erneut signieren.",
        "secure.step7": "Vor einem macOS-Update",
        "secure.updateStatus": "Secure Boot aus oder danach neu signieren",
        "secure.updateBody": "Ein Update ersetzt boot.efi. Vor dem Update Secure Boot ausschalten, oder nach dem Update und vor dem nächsten Neustart in Startklar neu signieren. Dasselbe gilt nach einem OpenCore-Update. Ohne signierte Recovery ist die Wiederherstellung bei aktivem Secure Boot nicht erreichbar.",
        "secure.efi": "EFI",
        "secure.replaceTitle": "Neuen Schlüssel erzeugen?",
        "secure.replace": "Ersetzen",
        "secure.replaceMessage": "Der alte Schlüssel wird nur ersetzt, wenn die Sicherung gelingt. Danach muss das neue Zertifikat ins BIOS, und OpenCore muss neu signiert werden. Sonst startet der Rechner mit Secure Boot nicht.",
        "secure.chooseStick": "Welchen Stick beschreiben?",
        "secure.cancel": "Abbrechen",
        "secure.sign": "Signieren",
        "footer.more": "Weitere NAS-Tools und Apps",
        "footer.link": "github.com/runlevel1977-del"
    ]

    private static let english: [String: String] = [
        "tab.devices": "Devices",
        "tab.secureBoot": "Secure Boot",
        "devices.wake": "Wake devices",
        "devices.empty": "No device yet. Enter a name and MAC address below.",
        "devices.new": "New device",
        "devices.namePlaceholder": "Name, for example NAS",
        "devices.macPlaceholder": "MAC address",
        "devices.add": "Add device",
        "devices.edit": "Edit",
        "devices.remove": "Remove",
        "devices.save": "Save",
        "devices.cancel": "Cancel",
        "devices.editTitle": "Edit device",
        "devices.macIncomplete": "MAC address incomplete",
        "devices.efiMount": "Mount EFI",
        "devices.launchAtLogin": "Open at login",
        "devices.help": "Switch on to wake the device with Wake-on-LAN. The Mac must be on the same network. Mount EFI finds the startup disk of this Mac.",
        "devices.language": "Language",
        "widget.empty": "Add devices in Startklar",
        "widget.backup": "Back up EFI",
        "widget.backupAction": "Back up",
        "widget.sign": "Sign",
        "menu.open": "Open Startklar",
        "menu.widget": "Show widget",
        "menu.quit": "Quit",
        "sign.confirmTitle": "Sign now?",
        "sign.confirmWidget": "Sign only if this certificate is in the BIOS or Secure Boot is still off. After a macOS update, sign again before restarting.",
        "sign.confirmApp": "Sign only if this certificate is in the BIOS or Secure Boot is still off. The app checks every file on a copy first.",
        "secure.intro": "The app creates the key, writes only the certificate to the stick, and signs OpenCore only after checking copies. The private key stays on the Mac and is excluded from Time Machine.",
        "secure.updateHint": "After a macOS or OpenCore update the files are often unsigned again. Leave Secure Boot off, or sign again before the next start.",
        "secure.step1": "Create key",
        "secure.newKey": "Create new key…",
        "secure.makeKey": "Create key",
        "secure.step2": "Back up EFI",
        "secure.backup": "Back up",
        "secure.timeMachine": "Back up to Time Machine",
        "secure.noFolder": "no folder",
        "secure.chooseFolder": "Choose folder",
        "secure.choose": "Choose",
        "secure.step3": "Certificate on USB stick",
        "secure.writeUSB": "Write to stick",
        "secure.usbHint": "FAT32 only. exFAT is not accepted. Only db.cer goes on the stick, never the private key.",
        "secure.step4": "Add it in the BIOS",
        "secure.biosOff": "leave Secure Boot off",
        "secure.bios1": "1. Leave Secure Boot Disabled.",
        "secure.bios2": "2. Open Key Management.",
        "secure.bios3": "3. Open Authorized Signatures or db.",
        "secure.bios4": "4. Choose Append, not Replace.",
        "secure.bios5": "5. Open the stick, folder SecureBoot, file db.cer.",
        "secure.bios6": "6. Save. Keep the Microsoft entries.",
        "secure.biosReplace": "Replace deletes the existing keys. Windows often will not start, and the screen can stay black because the graphics card ROM no longer loads.",
        "secure.step5": "Sign OpenCore, boot.efi and Recovery",
        "secure.signHint": "The app signs copies first. Only if the firmware hash matches does it write the real files, and it restores the old files if writing fails.",
        "secure.step6": "Turn Secure Boot on",
        "secure.afterDone": "only after “done, restart”",
        "secure.enableHint": "In the BIOS set Secure Boot to Enabled, mode Custom. If the computer stops: turn Secure Boot off again, then sign again in Startklar.",
        "secure.step7": "Before a macOS update",
        "secure.updateStatus": "turn Secure Boot off or sign again afterwards",
        "secure.updateBody": "An update replaces boot.efi. Turn Secure Boot off before the update, or sign again in Startklar after the update and before the next restart. The same applies after an OpenCore update. Without a signed Recovery, recovery is not reachable while Secure Boot is on.",
        "secure.efi": "EFI",
        "secure.replaceTitle": "Create a new key?",
        "secure.replace": "Replace",
        "secure.replaceMessage": "The old key is replaced only if the backup succeeds. After that the new certificate must go into the BIOS, and OpenCore must be signed again. Otherwise the computer will not start with Secure Boot.",
        "secure.chooseStick": "Which stick should be written?",
        "secure.cancel": "Cancel",
        "secure.sign": "Sign",
        "footer.more": "More NAS tools and apps",
        "footer.link": "github.com/runlevel1977-del"
    ]

    private static let englishStatus: [String: String] = [
        "bereit": "ready",
        "sende…": "sending…",
        "gesendet": "sent",
        "keine MAC-Adresse": "no MAC address",
        "fehlgeschlagen": "failed",
        "Suche EFI…": "Looking for EFI…",
        "Passwort…": "Password…",
        "Packe Zip…": "Packing zip…",
        "Verbinde Ziel…": "Connecting destination…",
        "Kopiere…": "Copying…",
        "Suche Recovery…": "Looking for Recovery…",
        "Sichere EFI…": "Backing up EFI…",
        "Prüfe Kopien…": "Checking copies…",
        "Schreibe…": "Writing…",
        "Prüfe erneut…": "Checking again…",
        "unterbrochen": "interrupted",
        "EFI nicht gefunden": "EFI not found",
        "Hänge aus…": "Unmounting…",
        "ausgehängt": "unmounted",
        "Aushängen fehlgeschlagen": "Unmount failed",
        "abgebrochen": "cancelled",
        "EFI ist leer": "EFI is empty",
        "fertig, neu starten": "done, restart",
        "fertig, Recovery nicht gefunden": "done, Recovery not found",
        "Schlüssel vorhanden": "Key present",
        "kein Schlüssel": "no key",
        "Secure Boot aus": "Secure Boot off",
        "Secure Boot unbekannt": "Secure Boot unknown",
        "Secure Boot an, Zertifikat im BIOS": "Secure Boot on, certificate in BIOS",
        "Zertifikat fehlt im BIOS": "certificate missing in BIOS",
        "BIOS-Schlüssel nicht lesbar": "BIOS keys not readable",
        "Recovery gerade nicht lesbar": "Recovery not readable right now",
        "Recovery gefunden": "Recovery found",
        "EFI mounten fehlgeschlagen": "Mounting EFI failed",
        "Kopieren fehlgeschlagen": "Copy failed",
        "boot.efi sichern fehlgeschlagen": "Backing up boot.efi failed",
        "Zip fehlgeschlagen": "Zip failed",
        "kein Sicherungsordner": "no backup folder",
        "Sicherungsordner fehlt": "backup folder missing",
        "Sicherungsordner nicht beschreibbar": "backup folder not writable",
        "Time Machine nicht eingerichtet": "Time Machine not set up",
        "Time Machine nicht erreichbar": "Time Machine not reachable",
        "OpenCore nicht auf der Start-EFI": "OpenCore not on the startup EFI",
        "boot.efi nicht gefunden": "boot.efi not found",
        "Schreiben fehlgeschlagen": "Write failed",
        "kein FAT32-Stick": "no FAT32 stick",
        "Stick wählen": "choose a stick",
        "privater Schlüssel auf dem Stick": "private key on the stick",
        "Zertifikat auf dem Stick stimmt nicht": "certificate on the stick does not match",
        "Schlüssel existiert schon": "key already exists",
        "Schlüssel erzeugen fehlgeschlagen": "Creating the key failed",
        "Zertifikat schreiben fehlgeschlagen": "Writing the certificate failed",
        "keine EFI-Datei": "not an EFI file",
        "Firmware-Hash hat sich geändert": "firmware hash changed",
        "Signatur passt nicht zum Firmware-Hash": "signature does not match the firmware hash",
        "boot.efi Trailer fehlt": "boot.efi trailer missing",
        "boot.efi Trailer verändert": "boot.efi trailer changed",
        "Attribut-Hash stimmt nicht": "attribute hash does not match",
        "config.plist fehlt": "config.plist missing"
    ]
}
