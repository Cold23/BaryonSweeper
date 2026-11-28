# Baryon Sweeper for macOS

A native macOS port of [khubik2/pysweeper](https://github.com/khubik2/pysweeper), with no Python.
It emulates a JigKick service battery through a USB-TTL adapter, so a PSP-1000, 2000 or 3000 boots
a Magic Memory Stick in service mode, for example to unbrick it.

## Download

Get the app from [Releases](https://github.com/Cold23/BaryonSweeper/releases/latest). It runs on
macOS 14 or later, on Apple Silicon and Intel. The app is not notarized, so the first time you open
it, macOS blocks it: open **System Settings → Privacy & Security** and click **Open Anyway**. The
release notes explain this step by step.

## Build

You need macOS 14 or later and the Xcode Command Line Tools.

```sh
scripts/build-app.sh
```

This creates `dist/Baryon Sweeper.app`, ad-hoc signed for your own Mac. To install, copy it to
/Applications.

## Build the probe

You need:

- a USB-to-TTL adapter (CP2102 or FT232 recommended; CH340 and PL2303 at your own risk)
- a 1N4148 diode and a 10 kΩ resistor
- a 4.2 V supply: a bench power supply, or a charged 3.6/3.7 V Li-ion cell
- the PSP's charger
- a way to touch the three battery contacts

Wire it as in Yoti's diagram in the [pysweeper README](https://github.com/khubik2/pysweeper#how-to).
The PSP's battery contacts are, from left to right in that picture, **−**, **K** (data) and **+**.

- TXD connects to the K line through the diode, with the diode's stripe (cathode) toward TXD.
- RXD connects straight to the K line.
- 3V3 connects to the K line through the 10 kΩ resistor.
- The K line goes to the middle (K) contact. GND goes to the − contact.
- The 4.2 V supply's + goes to the + contact, and its − to the − contact.
- Plug the charger into the PSP as well.

### The setup that worked

Tested on a PSP-3000 with date code 9B and a CP2102 adapter. It booted a DDCv10 Magic Memory Stick,
and **Install 6.61 ARK** restored the PSP. It needed all of this:

- **The 10 kΩ resistor from 3V3 to the K line.**
- **4.2 V from a bench supply on the + contact, and the charger plugged in, together.** With only
  the charger, the PSP held the K line at 0 V and never turned on. The log showed a single
  `Noise: 00` and nothing else. The pysweeper README says a charger can replace the 4.2 V supply;
  on this PSP it could not.

## Run the service

1. Insert the Magic Memory Stick into the PSP. Take the battery out and plug in the charger.
   Switch on the 4.2 V supply.
2. Plug the adapter into the Mac and open **Baryon Sweeper**. The adapter appears under **Port**
   as soon as macOS sees it, for example `CH340 – cu.usbserial-1410`. CP210x adapters may need the
   Silicon Labs driver.
3. Keep **Service mode** selected and click **Start Service**. The app sends a test line through
   the adapter and checks that the diode echoes it back.
4. When the status says **Waiting for the PSP**, connect −, K and + to the battery contacts and hold
   them steady. Do not press the power switch. The PSP turns on by itself.
5. The status changes to **PSP is talking** and then **Battery accepted**. The PSP boots from the
   Memory Stick within a second or two.

If something goes wrong, the status tells you which part failed:

| Message | Meaning |
|---|---|
| No echo from the adapter | TX, RX and the diode are not connected. Check the wiring. |
| The adapter's echo was garbled | A loose wire or a bad diode. |
| The data line is held at 0 V (after `Noise: 00`) | The PSP is not powered properly. Supply 4.2 V to + as well as the charger, and check the 10 kΩ resistor. |
| Received bytes that are not battery packets | The PSP is connected, but the ground or data contact is poor. |
| The adapter disconnected | The PSP drew power through the adapter. Check the 4.2 V supply and the charger. |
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

Status: unbricked a real PSP-3000 (date code 9B) with a CP2102 adapter; see
[The setup that worked](#the-setup-that-worked).

## Credits and license

- pysweeper (Baryon Sweeper): khubik2, dogecore, Proxima (handshake calculator), and the
  contributors listed in the app's About window. Ported in `Sources/SweeperCore`.
- Icon: drawn for this port from the SF Symbol `bolt.batteryblock.fill`.

pysweeper has no license file, so this port does not have one either.
