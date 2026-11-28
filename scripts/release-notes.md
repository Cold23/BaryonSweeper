A native macOS port of [pysweeper](https://github.com/khubik2/pysweeper). It emulates a JigKick
service battery through a USB-to-serial adapter, so a PSP-1000, 2000 or 3000 boots a Magic Memory
Stick in service mode. Make the stick with
[Magic Memory Stick Creator](https://github.com/Cold23/MagicMemoryStickCreator/releases/latest).

## Download

- **Baryon-Sweeper-@VERSION@.zip**: macOS 14 or later, Apple Silicon and Intel.

## Install

1. Unzip the download and drag the app to your Applications folder.
2. Open it. macOS says it cannot verify the app, because the app is not notarized by Apple. Click
   **Done**.
3. Open **System Settings → Privacy & Security**, scroll down to **Security**, and click
   **Open Anyway** next to the app. Confirm with your password. You only do this once.

Or run this in Terminal instead of steps 2 and 3:

```sh
xattr -dr com.apple.quarantine "/Applications/Baryon Sweeper.app"
```

## Hardware that worked

Tested on a PSP-3000 (date code 9B) with a CP2102 adapter:

- TXD → 1N4148 diode (stripe toward TXD) → K line. RXD → K line. 3V3 → 10 kΩ resistor → K line.
- K line → the middle battery contact. GND → the − contact.
- 4.2 V from a bench supply on the + and − contacts, **and** the PSP's charger plugged in. The
  charger alone was not enough: the PSP held the data line low and never turned on.

The [README](https://github.com/Cold23/BaryonSweeper#readme) has the full wiring guide and what each
message means.
