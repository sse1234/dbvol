# dbvol

Die macOS-Lautstärketasten (🔉 🔊 🔇) regeln ein USB-Audiogerät mit Hardware-Volume in **festen dB-Schritten**
(Standard: 1 dB) statt in den 16 Stufen von macOS. Gebaut für den Topping DX1 II, funktioniert mit jedem
Gerät, dessen USB-Treiber einen dB-Volume-Regler anbietet.

## Wie es funktioniert

- Ein Event-Tap fängt die Lautstärke- und Mute-Tasten ab, **aber nur**, wenn das aktive Ausgabegerät
  zu `--device` passt. Bei anderen Geräten (Kopfhörer, interne Lautsprecher) bleiben die Tasten unverändert.
- Jeder Tastendruck ändert die dB-Lautstärke des Geräts **relativ** um genau einen Schritt. Werte zwischen
  zwei Schritten rasten in Tastenrichtung ein (−20,3 → −20 bzw. −21). Ein Druck ändert nie mehr als einen Schritt.
- `--max-db` (Standard 0 dB) ist eine harte Obergrenze. Beim DX1 II ist die USB-Lautstärke eine zusätzliche
  digitale Absenkung vor dem Regler am Gerät: 0 dB heißt „so laut wie am Gerät eingestellt“, nie lauter.
- Statt des Lautstärke-Popups von macOS erscheint ein eigenes kleines Popup mit dem dB-Wert. Der
  Lautstärke-Regler in der Menüleiste geht weiter mit.

## Installieren

```bash
make test      # Logik-Tests, kein Gerätezugriff
make status    # nur lesen: aktives Gerät und dB-Werte
make install   # baut build/dbvol.app, installiert nach ~/Applications, startet als LaunchAgent
```

Beim ersten Start fragt macOS nach der **Bedienungshilfen**-Freigabe für `dbvol`
(Systemeinstellungen › Datenschutz & Sicherheit › Bedienungshilfen). Danach greift der Helper innerhalb von
3 Sekunden. Weil die App ad-hoc signiert ist, muss die Freigabe nach jedem `make install` mit neuem Build
eventuell neu erteilt werden: alten Eintrag entfernen, neu erlauben.

Optionen (in `Support/com.github.sse1234.dbvol.plist`, danach `make install`):

| Option | Standard | Bedeutung |
|---|---|---|
| `--device NAME` | `DX1 II` | Teil des Gerätenamens, `*` = jedes Gerät mit Hardware-Volume |
| `--step DB` | `1` | Schrittweite in dB |
| `--max-db DB` | `0` | Obergrenze |
| `--min-db DB` | `-127` | Untergrenze |
| `--no-hud` | – | kein eigenes Popup |
| `--verbose` | – | jeden Tastendruck nach `/tmp/dbvol.log` loggen |

```bash
make log        # Log ansehen
make uninstall  # LaunchAgent und App entfernen
```

## Hinweise

- CoreAudio merkt sich den letzten gesetzten Wert. Ändert man die Lautstärke am Gerät selbst (Drehregler), bekommt der
  Mac das nicht unbedingt mit. Beim DX1 II betrifft das nur die Lautstärke am Gerät, nicht die USB-Absenkung, die
  dbvol regelt.
- Gesteuert wird das Haupt-Element (`el0`), wenn das Gerät eines hat. Sonst bekommen alle Kanäle dieselbe
  Änderung, damit die Balance erhalten bleibt.
