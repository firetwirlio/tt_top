"""Host side of the SCU35 UART register bridge (fpga/uart/uart_bridge.vhd).

Frames, big-endian data:
    write: 'W' addr d3 d2 d1 d0  -> 'K'
    read:  'R' addr              -> d3 d2 d1 d0
    burst: 'B' addr n1 n0        -> n x (d3 d2 d1 d0), n reads of one address
    other command byte           -> '?'
The bridge drops a partial frame after 1 ms of silence, so on any error the link waits
that long, flushes and retries once.
"""
import glob
import struct
import time

import serial

# FT4232H interface 1 = UARTB (see fpga/xdc/scu35_uart.xdc)
DEFAULT_PORT_GLOB = "/dev/serial/by-id/*SCU35*-if01-port0"
BAUD = 1_000_000


class LinkError(Exception):
    pass


class Link:
    def __init__(self, port=None, baud=BAUD, timeout=0.2):
        if port is None:
            found = sorted(glob.glob(DEFAULT_PORT_GLOB))
            if not found:
                raise LinkError(f"no serial port matches {DEFAULT_PORT_GLOB}")
            port = found[0]
        self.ser = serial.Serial(port, baud, timeout=timeout)
        self.resync()

    def close(self):
        self.ser.close()

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()

    def resync(self):
        time.sleep(0.002)   # > bridge timeout: any partial frame is dropped
        self.ser.reset_input_buffer()

    def _transact(self, frame, nreply):
        for attempt in range(2):
            self.ser.write(frame)
            reply = self.ser.read(nreply)
            if len(reply) == nreply:
                return reply
            self.resync()
        raise LinkError(f"no reply to {frame.hex()} (got {reply.hex() or 'nothing'})")

    def write(self, addr, value):
        reply = self._transact(struct.pack(">cBI", b"W", addr, value & 0xFFFF_FFFF), 1)
        if reply != b"K":
            raise LinkError(f"write {addr:#04x}: reply {reply!r}")

    def read(self, addr):
        return struct.unpack(">I", self._transact(struct.pack(">cB", b"R", addr), 4))[0]

    def burst(self, addr, n):
        """n reads of one address (e.g. a FIFO port). Not retried: a retry would re-pop."""
        out = []
        while n > 0:
            k = min(n, 0xFFFF)
            frame = struct.pack(">cBH", b"B", addr, k)
            timeout = self.ser.timeout
            self.ser.timeout = timeout + 2 * 4 * k * 10 / self.ser.baudrate   # 2x line time
            try:
                self.ser.write(frame)
                reply = self.ser.read(4 * k)
            finally:
                self.ser.timeout = timeout
            if len(reply) != 4 * k:
                self.resync()
                raise LinkError(f"burst {addr:#04x}: {len(reply)} of {4 * k} bytes")
            out += struct.unpack(f">{k}I", reply)
            n -= k
        return out

    def read_signed(self, addr, bits):
        v = self.read(addr) & ((1 << bits) - 1)
        return v - (1 << bits) if v >> (bits - 1) else v
