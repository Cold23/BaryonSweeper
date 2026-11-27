#!/usr/bin/env python3
"""Try Baryon Sweeper without hardware: a fake PSP and one-wire adapter on a pseudo-terminal.

Echoes everything the app sends (like the adapter's diode), then plays syscon's side of a boot:
status requests, the serial number request and the battery authentication.

Usage: scripts/simulate-psp.py [path to the BaryonSweeper executable]
"""
import os, select, subprocess, sys, time

def frame(command, data=b""):
    body = bytes([0x5A, len(data) + 2, command]) + data
    return body + bytes([~sum(body) & 0xFF])

binary = sys.argv[1] if len(sys.argv) > 1 else "dist/Baryon Sweeper.app/Contents/MacOS/BaryonSweeper"
master, slave = os.openpty()
app = subprocess.Popen([binary], env={**os.environ, "SWEEPER_SIMULATED_PORT": os.ttyname(slave)})

boot = [frame(0x01), frame(0x0C), frame(0x16), frame(0x0D), frame(0x03),
        frame(0x80, bytes([0xD9]) + os.urandom(8)), frame(0x81), frame(0x07), frame(0x08)]
echo_done_at = None
next_request_at = None
received = b""
try:
    while app.poll() is None:
        ready, _, _ = select.select([master], [], [], 0.05)
        if ready:
            try:
                data = os.read(master, 1024)
            except OSError:
                break
            os.write(master, data)
            received += data
            if echo_done_at is None and b"\n" in received:
                echo_done_at = time.time()
                next_request_at = echo_done_at + 2      # time to "touch the probes"
        if next_request_at and time.time() >= next_request_at:
            os.write(master, boot.pop(0) if boot else frame(0x01))
            next_request_at = time.time() + (0.4 if boot else 2)
finally:
    if app.poll() is None:
        app.terminate()
