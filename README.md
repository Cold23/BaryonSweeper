# Baryon Sweeper for macOS

A native macOS port of [khubik2/pysweeper](https://github.com/khubik2/pysweeper), with no Python.
It emulates a JigKick service battery through a USB-TTL adapter, so a PSP-1000, 2000 or 3000 boots
a Magic Memory Stick in service mode, for example to unbrick it.

## Build

You need macOS 14 or later and the Xcode Command Line Tools.

```sh
scripts/build-app.sh
```

This creates `dist/Baryon Sweeper.app`, ad-hoc signed for your own Mac. To install, copy it to
/Applications.

## Build the probe

You need a USB-to-TTL adapter (CH340, CP2102, FTDI or PL2303), a 1N4148 diode, and a way to touch
the battery contacts. Wire it as in the
[pysweeper wiring diagram](https://github.com/khubik2/pysweeper#how-to):

- TX connects to RX through the diode, with the diode's stripe (cathode) toward TX.
- RX goes to the battery data contact. GND goes to the battery − contact.
- Power the PSP from its charger, because the adapter cannot supply enough current.

## Run the service

1. Insert the Magic Memory Stick into the PSP. Take the battery out and plug in the charger.
2. Plug the adapter into the Mac and open **Baryon Sweeper**. The adapter appears under **Port**
   as soon as macOS sees it, for example `CH340 – cu.usbserial-1410`. CP210x adapters may need the
   Silicon Labs driver.
3. Keep **Service mode** selected and click **Start Service**. The app sends a test line through
   the adapter and checks that the diode echoes it back.
4. When the status says **Waiting for the PSP**, touch the probes to the battery contacts. Do not
   press the power switch. The PSP turns on by itself.
5. The status changes to **PSP is talking** and then **Battery accepted**. The PSP boots from the
   Memory Stick within a second or two.

If something goes wrong, the status tells you which part failed:

| Message | Meaning |
|---|---|
| No echo from the adapter | TX, RX and the diode are not connected. Check the wiring. |
| The adapter's echo was garbled | A loose wire or a bad diode. |
| Received bytes that are not battery packets | The PSP is connected, but the ground or data contact is poor. |
| The adapter disconnected | The PSP drew power through the adapter. Plug in the charger. |
| No key for 0x… | This PSP's syscon uses a key that pysweeper does not have. |

Turn on **Show packets** to see every packet on the bus, and click **Copy** to share the log.

The emulator is a line-by-line port of pysweeper's protocol code. Its replies match pysweeper's
byte for byte. The tests check this against output captured from pysweeper itself. Differences:

- When the PSP asks for a key pysweeper does not have, the app sends a well-formed 16-byte
  placeholder. pysweeper sends 8 bytes, or stops on some requests.
- The app checks every packet's checksum and skips line noise instead of losing sync.
- If the adapter keeps disconnecting, the app stops after 10 seconds instead of retrying forever.

The pysweeper README recommends DDCv10 as the recovery Memory Stick for every PSP model. Make one
with Magic Memory Stick Creator, the companion app in `~/Documents/MagicMemoryStickCreator`.

## Development

```sh
scripts/test.sh             # unit tests, and the service loop on a pseudo-terminal
scripts/simulate-psp.py     # runs the app against a fake PSP, no hardware needed
```

The service-loop tests play the adapter and the PSP: they echo what the app sends, like the diode
does, and replay syscon's requests.

Status: tested on a pseudo-terminal only, not yet with a real adapter and PSP.

## Credits and license

- pysweeper (Baryon Sweeper): khubik2, dogecore, Proxima (handshake calculator), and the
  contributors listed in the app's About window. Ported in `Sources/SweeperCore`.
- Icon: drawn for this port from the SF Symbol `bolt.batteryblock.fill`.

pysweeper has no license file, so ask its authors before you publish this port.
