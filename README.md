# dbvol

Makes the macOS volume keys (🔉 🔊 🔇) control the **Topping DX1 II in fixed 1 dB steps**, directly in the
device's own volume. The display follows, and the knob, TOPPING Home and the Mac keys stay in step.
Other USB audio devices with hardware volume can be controlled through their USB Audio Class volume
(`--mode usb`).

## How it works

- An event tap intercepts the volume and mute keys, **but only** when the default output device matches
  `--device`. For any other device the keys behave as usual.
- **`--mode hid` (default, DX1 II):** dbvol talks to the DX1 II over its vendor-specific HID interface, using the
  "DX1 II Next" protocol that TOPPING Home also uses (see below).
  - At startup dbvol reads the output state and then follows every report the device sends. Unless a TOPPING
    Home session is running, the DX1 II does **not** report knob turns on its own, so dbvol re-reads the state
    every 0.4 s (read-only). Every key press steps from the value **last reported by the device**.
  - When the volume, mute or output is changed on the device itself, dbvol shows the new value in its popup.
  - A key press sends one frame of at most ±1 dB. The next one is only sent once the device has confirmed the
    previous one. Without a confirmation, dbvol re-reads the state.
  - Without a known state dbvol sends nothing. If the DX1 II is not reachable over HID, macOS handles the keys.
  - dbvol controls the output the knob controls (headphones, line out, both, or optical). A fixed 0 dB output
    is left alone.
- **`--mode usb`:** controls the volume of the USB audio interface (UAC2 Feature Unit). On the DX1 II this is an
  **additional** digital attenuation in front of the device volume; 0 dB there means "no attenuation".
- `--max-db` is a hard upper limit (default 0 dB).
- Instead of the macOS volume popup, dbvol shows its own small popup with the confirmed dB value.

## Installation

Requires macOS 13 or later and Swift 5.10 (Xcode or the command line tools).

```bash
make test      # logic and protocol tests, no device access
make status    # default device, USB volume and DX1 II state (queries the device)
make install   # builds build/dbvol.app, installs it to ~/Applications and starts it as a LaunchAgent
```

On first start macOS asks for **Accessibility** permission for `dbvol`.

**After every new build** the old permission no longer applies, because the app is only ad-hoc signed. The
switch in System Settings still shows "on" but has no effect. To grant it again:

```bash
tccutil reset Accessibility com.github.sse1234.dbvol
launchctl kickstart -k gui/$(id -u)/com.github.sse1234.dbvol
```

Then allow it in the macOS prompt.

Options (set in `Support/com.github.sse1234.dbvol.plist`, then run `make install`):

| Option | Default | Meaning |
|---|---|---|
| `--mode hid\|usb` | `hid` | Device volume over HID (DX1 II) or USB Audio Class volume |
| `--device NAME` | `DX1 II` | Part of the output device name, `*` = any device with hardware volume |
| `--step DB` | `1` | Step size in dB |
| `--max-db DB` | `0` | Upper limit |
| `--min-db DB` | `-127` | Lower limit (DX1 II: at most −99) |
| `--no-hud` | – | No popup of its own |
| `--verbose` | – | Log key presses and device reports to `/tmp/dbvol.log` |

```bash
make log        # follow the log
make uninstall  # remove the LaunchAgent and the app
```

## DX1 II "Next" HID protocol

Vendor-specific HID interface (usage page `0xFF00`, 16-byte reports without report ID). Worked out from
TOPPING Home (its web app and its HID traffic) for interoperability, and verified against the device.

```
22 33 <type> <total> <index> <cmd hi> <cmd lo> <data u32 BE> <crc16 | 00 00> 66 77 00
type: 0x10 read, 0x20 write, 0x21 write acknowledgement
```

Block `outputState` (`cmd 0x810a`, 12 frames):

| Frame | Content |
|---|---|
| 1 | Protocol version |
| 2 | State: bits 0–2 outputs (line 1, headphones 2, optical 4), bit 3 fixed 0 dB, bit 5 knob controls optical |
| 3–6 | Volume for headphones, line out, line out + headphones, optical: raw 0…990, dB = raw/10 − 99 |
| 7 | Mute: bit 0 analog, bit 1 optical |
| 8–12 | Snapshot values |

- Read: `22 33 10 01 01 81 0a 00 00 00 00 00 00 66 77 00`. The device answers with 12 frames of type `0x10`.
- Write, for example headphones to −27 dB: `22 33 20 0c 03 81 0a 00 00 02 d0 00 00 66 77 00`.
  The device acknowledges with the whole block as type `0x21`.
- Knob: only while a TOPPING Home session is running does the device push changes on its own, as
  `22 33 20 0c 03 81 0a <raw>`. Otherwise it only sends short `cmd 0x7100` frames without the value. The first
  detent only wakes the display.
- Right after plugging in, the device answers with an all-zero block until it has booted.
- The older DX1 command `0x7601` is ignored by this firmware.

## Disclaimer

dbvol is an independent project and is not affiliated with, endorsed by or supported by TOPPING. "TOPPING",
"DX1 II" and "TOPPING Home" are names of their respective owners and are used here only to describe
compatibility. Use at your own risk: dbvol changes the volume of your audio device.

## License

[MIT](LICENSE)
