#!/usr/bin/env python3
"""SCU35 UART loopback check, against fpga/bringup/uart_loop_top.vhd.

Sends every byte value 0..255 on each SCU35 serial port and checks the echo. The FPGA adds
the port index to each byte (UARTB +0, UARTC +1, UARTD +2), so the echo also tells which
ttyUSB is which. Prints @@CHECK lines and exits 1 on any failure.

    python3 hil/host/uart_loopback.py [--baud 1000000] [--port /dev/ttyUSB1 ...]
"""
import argparse
import glob
import sys

import serial

PORT_NAMES = ("uartb", "uartc", "uartd")


def scu35_ports():
    return sorted(glob.glob("/dev/serial/by-id/*SCU35*"))


def check_port(path, baud):
    """Return (port index or None, number of bytes echoed back correctly)."""
    sent = bytes(range(256))
    with serial.Serial(path, baud, timeout=0.5) as s:
        s.reset_input_buffer()
        s.write(sent)
        got = s.read(len(sent))
    if len(got) != len(sent):
        return None, len(got)
    offset = (got[0] - sent[0]) % 256
    good = sum((g - b) % 256 == offset for g, b in zip(got, sent))
    if offset >= len(PORT_NAMES):
        return None, good
    return offset, good


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--baud", type=int, default=1_000_000)
    ap.add_argument("--port", action="append", help="serial port (default: all SCU35 ports)")
    args = ap.parse_args()

    ports = args.port or scu35_ports()
    print(f"@@CHECK fpga.uart.ports {'PASS' if len(ports) == 3 else 'FAIL'} value={len(ports)}")
    fails = len(ports) != 3
    seen = set()
    for path in ports:
        idx, good = check_port(path, args.baud)
        name = PORT_NAMES[idx] if idx is not None else "unknown"
        ok = idx is not None and good == 256 and idx not in seen
        seen.add(idx)
        fails |= not ok
        print(f"{path} -> {name}: {good}/256 bytes echoed")
        print(f"@@CHECK fpga.uart.loopback.{name} {'PASS' if ok else 'FAIL'} value={good}")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
