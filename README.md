# Startklar

Startklar is a Mac app for waking NAS devices, watching the local network speed, mounting and backing up the startup EFI, and preparing Secure Boot for OpenCore. It stays in the menu bar and keeps a desktop widget on screen after the main window is closed.

The interface is available in **English** and **German**. Further NAS tools and apps are on the developer page: [github.com/runlevel1977-del](https://github.com/runlevel1977-del).

![Startklar desktop widget](screenshots/startklar-desktop-widget.jpg)

## Download

| What you need | Where to go |
|---|---|
| **Installer** | **[Releases → Latest](https://github.com/runlevel1977-del/Startklar/releases/latest)** → `Startklar-Installer.dmg` |
| **Source** | This repository |

The green **Code → Download ZIP** button downloads the source, not the installer. Use the DMG from Releases.

**Requirements:** macOS 15 or later. The app and the installer are universal builds for Intel and Apple Silicon.

The current build is ad-hoc signed. Other Macs may see a Gatekeeper warning until the app is signed with a Developer ID and notarized.

## Install

1. Open `Startklar-Installer.dmg`.
2. Open **Startklar installieren**.
3. Choose **Deutsch** or **English**.
4. Click **Install** / **Installieren**.

The installer writes the chosen language, copies Startklar to `~/Applications/Startklar.app`, and opens the app. After that, Startklar stays in the menu bar at the top of the screen. The desktop widget stays visible even when the main window is closed.

Open the window again from the Startklar icon in the menu bar. **Quit** / **Beenden** in that menu ends the app and removes the widget until the next start.

## What Startklar can do

- Wake one or more NAS devices with Wake-on-LAN.
- Add, edit, and remove devices by name and MAC address.
- Show the current download and upload speed of this Mac.
- Mount and unmount the EFI partition of the startup disk.
- Back up the EFI contents as a zip file to Time Machine or to a folder you choose.
- Create a Secure Boot key pair on the Mac.
- Write only the public certificate to a FAT32 USB stick, never the private key.
- Sign OpenCore, `boot.efi`, and Recovery copies first, then write the real files only if the firmware hash matches.
- Restore the previous EFI files if writing fails.
- Warn when `boot.efi` or OpenCore is unsigned again after an update.
- Keep a small desktop widget for wake, EFI mount, EFI backup, and signing.
- Start at login, if that option is on.

## Devices and network

![Devices in German](screenshots/startklar-devices-de.png)

![Devices in English](screenshots/startklar-devices-en.png)

The **Devices** / **Geräte** tab shows the time, the date, and the current network speed.

### Wake a NAS

1. Enter a name and the MAC address of the NAS.
2. Click **Add device** / **Gerät hinzufügen**.
3. Switch the device on. Startklar sends a Wake-on-LAN packet.

The Mac must be on the same network as the NAS. Wake-on-LAN must be enabled on the NAS. If the MAC address is incomplete, Startklar does not add the device.

**Edit** / **Bearbeiten** changes the name or the MAC address later. **Remove** / **Entfernen** deletes the device from the list.

### EFI

**Mount EFI** / **EFI mounten** finds the EFI partition of the disk this Mac started from. macOS asks for the administrator password when the partition is not mounted yet. Switching the control off unmounts that EFI again.

This is the startup EFI of this Mac. Other disks are left alone.

### Language and login

**Open at login** / **Beim Anmelden starten** starts Startklar after you log in, with the widget on the desktop.

**Language** / **Sprache** switches the window, the widget, the menu bar, and the USB note between English and German.

## Desktop widget

The widget sits on the desktop and shows:

- download and upload speed
- each NAS with its wake switch
- **Mount EFI**
- **Back up EFI**
- **Sign**

Drag the widget by the speed bar at the top. Closing the Startklar window leaves the widget in place. The menu bar icon can show the widget again.

Signing from the widget asks for confirmation first. Sign only if this certificate is already in the BIOS, or if Secure Boot is still off.

## Secure Boot

![Secure Boot in German](screenshots/startklar-secure-boot-de.png)

![Secure Boot in English](screenshots/startklar-secure-boot-en.png)

The **Secure Boot** tab is a separate page because this part is longer and more careful than waking a NAS. The app creates the key, writes only the certificate to the stick, and signs OpenCore only after checking copies. The private key stays on the Mac in `~/Library/Application Support/Startklar/keys` and is excluded from Time Machine.

The status line shows whether Secure Boot is off, unknown, or on, and whether this certificate is already in the BIOS. If Secure Boot is on and the certificate is missing, signing stays blocked.

### Step 1 — Create the key

**Create key** / **Schlüssel erzeugen** makes a new key pair. If a key already exists, **Create new key…** asks before replacing it. The old key is replaced only if the backup of that key succeeds.

After a new key, the new certificate must go into the BIOS, and OpenCore must be signed again. Otherwise the Mac will not start with Secure Boot on.

### Step 2 — Back up the EFI

**Back up** / **Sichern** mounts the startup EFI if needed, packs its contents into a zip file, and copies that zip to Time Machine or to a folder you choose. Keep this backup. It is the way back if a later write fails or if you need the unsigned files again.

### Step 3 — Write the certificate to USB

Use a **FAT32** stick. exFAT is rejected.

**Write to stick** / **Auf Stick schreiben** copies only `db.cer` into the folder `SecureBoot` and writes `BIOS.txt` with the BIOS steps. The private key is never copied. If more than one FAT32 stick is connected, Startklar asks which one to use.

### Step 4 — Add the certificate in the BIOS

Leave Secure Boot **Disabled** while you do this.

1. Open Key Management.
2. Open Authorized Signatures, also called `db`.
3. Choose **Append**, not Replace.
4. Open the stick, folder `SecureBoot`, file `db.cer`.
5. Save. Keep the Microsoft entries.

**Replace** deletes the existing keys. Windows often will not start after that, and the screen can stay black because the graphics card ROM no longer loads.

### Step 5 — Sign OpenCore, boot.efi, and Recovery

**Sign** / **Signieren** first signs copies. Only if the firmware hash matches does it write the real files. If writing fails, Startklar puts the old files back.

The app looks for Recovery `boot.efi`. If Recovery is not readable, the status says so. Without a signed Recovery, recovery is not reachable while Secure Boot is on.

When signing finishes, restart only after the status says **done, restart** / **fertig, neu starten**.

### Step 6 — Turn Secure Boot on

In the BIOS set Secure Boot to **Enabled**, mode **Custom**. If the Mac stops during start: turn Secure Boot off again, then sign again in Startklar.

### Step 7 — Before a macOS update

A macOS update replaces `boot.efi`. Before the update, turn Secure Boot off. Or, after the update and before the next restart, sign again in Startklar. The same applies after an OpenCore update.

If Startklar finds unsigned files, it shows a warning. Leave Secure Boot off, or sign again before the next start.

## How signing works

Startklar signs EFI files the way the firmware checks them. It hashes the PE image with the EDK2 rules: the checksum and the certificate table are skipped, the sections are hashed in file order, and the extra bytes after the hashed size are included, without the certificate itself.

`boot.efi` keeps its Apple trailer. A short stub that is not an Authenticode signature is left in place. The certificate block is padded so a later re-sign still matches.

The private key never goes onto the USB stick and never into the EFI backup zip.

## Data on this Mac

| What | Where |
|---|---|
| Devices, language, backup folder | `~/Library/Application Support/Startklar/config.json` |
| Secure Boot keys | `~/Library/Application Support/Startklar/keys` |
| EFI zip backups made before signing | `~/Library/Application Support/Startklar/backups` |

Do not copy `db.key` to a USB stick or share it.

## Build from source

```bash
./build.sh
```

The script builds the universal app and the installer, then writes `build/Startklar-Installer.dmg`. A self-check is available with:

```bash
~/Applications/Startklar.app/Contents/MacOS/Startklar --self-check
```

## More NAS tools

Further NAS tools and apps: [github.com/runlevel1977-del](https://github.com/runlevel1977-del).

---

# Startklar

Startklar ist eine Mac-App zum Wecken von NAS-Geräten, zum Anzeigen der Netzwerkgeschwindigkeit, zum Mounten und Sichern der Start-EFI und zum Vorbereiten von Secure Boot für OpenCore. Die App bleibt oben in der Menüleiste. Das Widget bleibt auf dem Schreibtisch, auch wenn das Hauptfenster geschlossen ist.

Die Oberfläche gibt es auf **Deutsch** und **Englisch**. Weitere NAS-Tools und Apps stehen auf der Entwicklerseite: [github.com/runlevel1977-del](https://github.com/runlevel1977-del).

![Startklar Widget auf dem Schreibtisch](screenshots/startklar-desktop-widget.jpg)

## Download

| Was du brauchst | Wohin |
|---|---|
| **Installer** | **[Releases → Latest](https://github.com/runlevel1977-del/Startklar/releases/latest)** → `Startklar-Installer.dmg` |
| **Quellcode** | Dieses Repository |

Der grüne Knopf **Code → Download ZIP** lädt den Quellcode, nicht den Installer. Nimm die DMG aus Releases.

**Voraussetzung:** macOS 15 oder neuer. App und Installer sind Universal-Builds für Intel und Apple Silicon.

Der aktuelle Build ist ad-hoc signiert. Auf anderen Macs kann Gatekeeper warnen, bis die App mit einer Developer ID signiert und notarisiert ist.

## Installation

1. `Startklar-Installer.dmg` öffnen.
2. **Startklar installieren** öffnen.
3. **Deutsch** oder **English** wählen.
4. **Installieren** klicken.

Der Installer speichert die gewählte Sprache, legt Startklar nach `~/Applications/Startklar.app` und öffnet die App. Danach bleibt Startklar oben in der Menüleiste. Das Widget bleibt sichtbar, auch wenn das Hauptfenster zu ist.

Das Fenster öffnest du wieder über das Startklar-Symbol in der Menüleiste. **Beenden** in diesem Menü beendet die App und nimmt das Widget bis zum nächsten Start weg.

## Was Startklar kann

- Ein oder mehrere NAS per Wake-on-LAN wecken.
- Geräte mit Name und MAC-Adresse eintragen, bearbeiten und entfernen.
- Die aktuelle Download- und Upload-Geschwindigkeit dieses Macs zeigen.
- Die EFI-Partition der Startplatte mounten und wieder aushängen.
- Den EFI-Inhalt als Zip auf Time Machine oder in einen gewählten Ordner sichern.
- Ein Secure-Boot-Schlüsselpaar auf dem Mac erzeugen.
- Nur das öffentliche Zertifikat auf einen FAT32-USB-Stick schreiben, nie den privaten Schlüssel.
- OpenCore, `boot.efi` und Recovery zuerst an Kopien signieren und die echten Dateien nur schreiben, wenn der Firmware-Hash stimmt.
- Die alten EFI-Dateien wiederherstellen, wenn das Schreiben fehlschlägt.
- Warnen, wenn `boot.efi` oder OpenCore nach einem Update wieder unsigniert ist.
- Ein kleines Widget für Wecken, EFI mounten, EFI sichern und Signieren bereithalten.
- Beim Anmelden starten, wenn diese Option an ist.

## Geräte und Netzwerk

![Geräte auf Deutsch](screenshots/startklar-devices-de.png)

![Geräte auf Englisch](screenshots/startklar-devices-en.png)

Der Tab **Geräte** zeigt Uhrzeit, Datum und die aktuelle Netzwerkgeschwindigkeit.

### NAS wecken

1. Name und MAC-Adresse des NAS eintragen.
2. **Gerät hinzufügen** klicken.
3. Den Schalter des Geräts einschalten. Startklar sendet ein Wake-on-LAN-Paket.

Der Mac muss im selben Netz wie das NAS sein. Wake-on-LAN muss am NAS eingeschaltet sein. Ist die MAC-Adresse unvollständig, trägt Startklar das Gerät nicht ein.

**Bearbeiten** ändert später Name oder MAC-Adresse. **Entfernen** nimmt das Gerät aus der Liste.

### EFI

**EFI mounten** sucht die EFI-Partition der Platte, von der dieser Mac gestartet ist. macOS fragt nach dem Administratorpasswort, wenn die Partition noch nicht gemountet ist. Schalter aus hängt diese EFI wieder aus.

Gemeint ist die Start-EFI dieses Macs. Andere Platten bleiben unberührt.

### Sprache und Anmeldung

**Beim Anmelden starten** öffnet Startklar nach der Anmeldung, mit dem Widget auf dem Schreibtisch.

**Sprache** stellt Fenster, Widget, Menüleiste und den USB-Hinweis auf Deutsch oder Englisch um.

## Widget auf dem Schreibtisch

Das Widget zeigt:

- Download- und Upload-Geschwindigkeit
- jedes NAS mit seinem Weckschalter
- **EFI mounten**
- **EFI sichern**
- **Signieren**

Verschieben geht an der Geschwindigkeitsleiste oben. Schließt du das Startklar-Fenster, bleibt das Widget stehen. Über das Symbol in der Menüleiste lässt sich das Widget wieder zeigen.

Signieren aus dem Widget fragt vorher nach. Signiere nur, wenn dieses Zertifikat schon im BIOS steht oder Secure Boot noch aus ist.

## Secure Boot

![Secure Boot auf Deutsch](screenshots/startklar-secure-boot-de.png)

![Secure Boot auf Englisch](screenshots/startklar-secure-boot-en.png)

Der Tab **Secure Boot** ist eine eigene Seite, weil dieser Teil länger und vorsichtiger ist als das Wecken eines NAS. Die App erzeugt den Schlüssel, schreibt nur das Zertifikat auf den Stick und signiert OpenCore erst nach einer Prüfung an Kopien. Der private Schlüssel bleibt auf dem Mac unter `~/Library/Application Support/Startklar/keys` und wird von Time Machine ausgenommen.

Die Statuszeile zeigt, ob Secure Boot aus, unbekannt oder an ist und ob dieses Zertifikat schon im BIOS steht. Ist Secure Boot an und das Zertifikat fehlt, bleibt Signieren gesperrt.

### Schritt 1 — Schlüssel erzeugen

**Schlüssel erzeugen** legt ein neues Schlüsselpaar an. Gibt es schon einen Schlüssel, fragt **Neuen Schlüssel erzeugen…** vor dem Ersetzen. Der alte Schlüssel wird nur ersetzt, wenn die Sicherung dieses Schlüssels gelingt.

Nach einem neuen Schlüssel muss das neue Zertifikat ins BIOS, und OpenCore muss neu signiert werden. Sonst startet der Mac mit Secure Boot nicht.

### Schritt 2 — EFI sichern

**Sichern** mountet die Start-EFI falls nötig, packt den Inhalt in eine Zip-Datei und kopiert diese Zip auf Time Machine oder in einen gewählten Ordner. Diese Sicherung behalten. Damit kommst du zurück, wenn ein späteres Schreiben fehlschlägt oder du die unsignierten Dateien wieder brauchst.

### Schritt 3 — Zertifikat auf USB schreiben

Nimm einen **FAT32**-Stick. exFAT wird abgelehnt.

**Auf Stick schreiben** kopiert nur `db.cer` in den Ordner `SecureBoot` und schreibt `BIOS.txt` mit den BIOS-Schritten. Der private Schlüssel wird nie kopiert. Sind mehrere FAT32-Sticks angeschlossen, fragt Startklar, welcher beschrieben werden soll.

### Schritt 4 — Zertifikat im BIOS eintragen

Secure Boot dabei auf **Disabled** lassen.

1. Key Management öffnen.
2. Authorized Signatures öffnen, auch `db` genannt.
3. **Append** wählen, nicht Replace.
4. Stick öffnen, Ordner `SecureBoot`, Datei `db.cer`.
5. Speichern. Microsoft-Einträge behalten.

**Replace** löscht die vorhandenen Schlüssel. Windows startet danach oft nicht mehr, und der Bildschirm kann schwarz bleiben, weil das Grafikkarten-ROM nicht mehr lädt.

### Schritt 5 — OpenCore, boot.efi und Recovery signieren

**Signieren** signiert zuerst Kopien. Nur wenn der Firmware-Hash stimmt, schreibt die App die echten Dateien. Schlägt das Schreiben fehl, stellt Startklar die alten Dateien wieder her.

Die App sucht die Recovery-`boot.efi`. Ist Recovery nicht lesbar, sagt der Status das. Ohne signierte Recovery ist die Wiederherstellung bei aktivem Secure Boot nicht erreichbar.

Nach dem Signieren erst neu starten, wenn der Status **fertig, neu starten** zeigt.

### Schritt 6 — Secure Boot einschalten

Im BIOS Secure Boot auf **Enabled**, Modus **Custom**. Bleibt der Mac beim Start stehen: Secure Boot wieder aus, dann in Startklar erneut signieren.

### Schritt 7 — Vor einem macOS-Update

Ein macOS-Update ersetzt `boot.efi`. Vor dem Update Secure Boot ausschalten. Oder nach dem Update und vor dem nächsten Neustart in Startklar neu signieren. Dasselbe gilt nach einem OpenCore-Update.

Findet Startklar unsignierte Dateien, zeigt es eine Warnung. Secure Boot aus lassen oder vor dem nächsten Start neu signieren.

## Wie das Signieren arbeitet

Startklar signiert EFI-Dateien so, wie die Firmware sie prüft. Der PE-Hash folgt den EDK2-Regeln: Prüfsumme und Zertifikatstabelle werden übersprungen, die Sektionen werden in Dateireihenfolge gehasht, und die Extra-Bytes nach der gehashten Größe kommen dazu, ohne das Zertifikat selbst.

`boot.efi` behält seinen Apple-Trailer. Ein kurzer Stummel, der keine Authenticode-Signatur ist, bleibt stehen. Der Zertifikatsblock wird aufgefüllt, damit ein späteres erneutes Signieren weiter passt.

Der private Schlüssel kommt nie auf den USB-Stick und nie in die EFI-Sicherungs-Zip.

## Daten auf diesem Mac

| Was | Wo |
|---|---|
| Geräte, Sprache, Sicherungsordner | `~/Library/Application Support/Startklar/config.json` |
| Secure-Boot-Schlüssel | `~/Library/Application Support/Startklar/keys` |
| EFI-Zip-Sicherungen vor dem Signieren | `~/Library/Application Support/Startklar/backups` |

`db.key` nicht auf einen USB-Stick kopieren und nicht weitergeben.

## Aus dem Quellcode bauen

```bash
./build.sh
```

Das Skript baut die Universal-App und den Installer und schreibt `build/Startklar-Installer.dmg`. Den Selbsttest startest du mit:

```bash
~/Applications/Startklar.app/Contents/MacOS/Startklar --self-check
```

## Weitere NAS-Tools

Weitere NAS-Tools und Apps: [github.com/runlevel1977-del](https://github.com/runlevel1977-del).
