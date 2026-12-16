# dbvol

Die macOS-Lautstärketasten (🔉 🔊 🔇) regeln den **Topping DX1 II in festen 1-dB-Schritten**, direkt in der
Gerätelautstärke: Das Display geht mit, und Drehknopf, TOPPING Home und Mac-Tasten bleiben im Gleichstand.
Andere USB-Audiogeräte mit Hardware-Volume lassen sich über die USB-Audio-Lautstärke regeln (`--mode usb`).

## Wie es funktioniert

- Ein Event-Tap fängt die Lautstärke- und Mute-Tasten ab, **aber nur**, wenn das aktive Ausgabegerät zu
  `--device` passt. Bei anderen Geräten bleiben die Tasten unverändert.
- **`--mode hid` (Standard, DX1 II):** dbvol spricht über das herstellereigene HID-Interface des DX1 II das
  „DX1 II Next“-Protokoll, das auch TOPPING Home benutzt (siehe unten).
  - Beim Start fragt dbvol den Ausgangszustand ab und liest danach jede Meldung des Geräts mit. Ohne laufende
    TOPPING-Home-Sitzung meldet der DX1 II Drehungen am Knopf **nicht** von sich aus. Deshalb liest dbvol den
    Zustand alle 0,4 s neu (nur lesen). Jeder Tastendruck rechnet vom zuletzt **vom Gerät gemeldeten** Wert aus.
  - Ändern sich Lautstärke, Mute oder Ausgang am Gerät selbst, zeigt dbvol den neuen Wert im Popup an.
  - Ein Tastendruck ist ein Frame mit höchstens ±1 dB. Der nächste darf erst raus, wenn das Gerät den
    vorherigen bestätigt hat. Kommt keine Bestätigung, liest dbvol den Zustand neu.
  - Ohne bekannten Zustand sendet dbvol nichts. Ist der DX1 II per HID nicht erreichbar, regelt macOS selbst.
  - Geregelt wird der Ausgang, den auch der Drehknopf regelt (Kopfhörer, Line-Out, beide oder optisch).
    Ein fester 0-dB-Ausgang wird nicht angefasst.
- **`--mode usb`:** regelt die Lautstärke der USB-Audio-Schnittstelle (UAC2 Feature Unit). Beim DX1 II ist das
  eine **zusätzliche** digitale Absenkung vor der Gerätelautstärke. 0 dB bedeutet dort „keine Absenkung“.
- `--max-db` ist eine harte Obergrenze (Standard 0 dB).
- Statt des Lautstärke-Popups von macOS erscheint ein eigenes kleines Popup mit dem bestätigten dB-Wert.

## Installieren

```bash
make test      # Logik- und Protokolltests, kein Gerätezugriff
make status    # aktives Gerät, USB-Lautstärke und DX1-II-Zustand (fragt den Zustand beim Gerät ab)
make install   # baut build/dbvol.app, installiert nach ~/Applications, startet als LaunchAgent
```

Beim ersten Start fragt macOS nach der **Bedienungshilfen**-Freigabe für `dbvol`.

**Nach jedem neuen Build** gilt die alte Freigabe nicht mehr, weil die App nur ad-hoc signiert ist. Der
Schalter steht dann zwar noch auf „an“, wirkt aber nicht. So erteilst du sie neu:

```bash
tccutil reset Accessibility com.github.sse1234.dbvol
launchctl kickstart -k gui/$(id -u)/com.github.sse1234.dbvol
```

Danach in der Abfrage von macOS erlauben.

Optionen (in `Support/com.github.sse1234.dbvol.plist`, danach `make install`):

| Option | Standard | Bedeutung |
|---|---|---|
| `--mode hid\|usb` | `hid` | Gerätelautstärke per HID (DX1 II) oder USB-Audio-Lautstärke |
| `--device NAME` | `DX1 II` | Teil des Gerätenamens, `*` = jedes Gerät mit Hardware-Volume |
| `--step DB` | `1` | Schrittweite in dB |
| `--max-db DB` | `0` | Obergrenze |
| `--min-db DB` | `-127` | Untergrenze (DX1 II: höchstens −99) |
| `--no-hud` | – | kein eigenes Popup |
| `--verbose` | – | Tastendrücke und Gerätemeldungen nach `/tmp/dbvol.log` |

```bash
make log        # Log ansehen
make uninstall  # LaunchAgent und App entfernen
```

## DX1 II „Next“-HID-Protokoll

Herstellereigenes HID-Interface (Usage Page `0xFF00`, 16-Byte-Reports ohne Report-ID). Ermittelt aus
TOPPING Home und gegen das Gerät verifiziert.

```
22 33 <typ> <anzahl> <frame> <cmd hi> <cmd lo> <daten u32 BE> <crc16 | 00 00> 66 77 00
typ: 0x10 lesen, 0x20 schreiben, 0x21 Schreibbestätigung
```

Block `outputState` (`cmd 0x810a`, 12 Frames):

| Frame | Inhalt |
|---|---|
| 1 | Protokollversion |
| 2 | Zustand: Bits 0–2 Ausgänge (Line 1, KH 2, Opt 4), Bit 3 fest 0 dB, Bit 5 optisch steuern |
| 3–6 | Lautstärke Kopfhörer, Line-Out, Line-Out + KH, optisch: raw 0…990, dB = raw/10 − 99 |
| 7 | Mute: Bit 0 analog, Bit 1 optisch |
| 8–12 | Snapshot-Werte |

- Lesen: `22 33 10 01 01 81 0a 00 00 00 00 00 00 66 77 00`. Das Gerät antwortet mit 12 Frames vom Typ `0x10`.
- Schreiben, zum Beispiel Kopfhörer auf −27 dB: `22 33 20 0c 03 81 0a 00 00 02 d0 00 00 66 77 00`.
  Das Gerät bestätigt mit dem ganzen Block vom Typ `0x21`.
- Drehknopf: Das Gerät sendet die Änderung von selbst als `22 33 20 0c 03 81 0a <raw>`. Die erste Raste weckt
  nur das Display.
- Der ältere DX1-Befehl `0x7601` wird von dieser Firmware ignoriert.
